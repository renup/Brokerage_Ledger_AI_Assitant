import argparse
import asyncio
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

from assistant.clients.embeddings import embed_texts_for_search
from assistant.config import settings
from assistant.services.answer_guard import AnswerGuard
from assistant.services.agent import Token, ToolRound
from assistant.services.answer_parts import answer_routed_parts_in_order
from assistant.services.chat_service import ChatService
from assistant.services.routed_parts import route_message_as_one_request
from assistant.services.tool_router import ToolRouter, route_customer_message
from assistant.tools import ALL_TOOLS
from assistant.tools.base import ToolContext, ToolGroup
from assistant.tools.registry import ToolRegistry
from evals.demo_ledger import DEMO_TODAY, DemoLedger
from evals.run_tool_eval import build_messages
from evals.langfuse_exam import ExamRecorder

DATASET = Path(__file__).parent / "answer_quality.jsonl"
ARTICLES_FOLDER = Path(__file__).parent.parent / "assistant" / "knowledge" / "help_center"
REGISTRY = ToolRegistry(ALL_TOOLS)
ROUTER = ToolRouter()

# Phrases that count as an honest "I don't know". The model words this differently each time.
ADMITS_IT_DOES_NOT_KNOW = [
    "don't have", "do not have", "doesn't say", "does not say", "not sure", "no information",
    "can't find", "cannot find", "unable to", "not able to", "can't help with", "cannot help with",
    "doesn't have", "does not have", "can only help", "only help with", "connect you", "speak to a person", "talk to a person",
]


# One JSON object per line: {"id", "question"} plus any of: "must_state" (a list of facts; each fact is a list
# of acceptable wordings), "must_say_unknown": true (the help center has nothing on it), "must_cite" (titles of
# the articles that must come back as sources) or "must_cite_nothing": true (no article should come back)
def load_cases(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


# The title of every article, e.g. "Moving money to your bank": the first line of each file without its "# "
def all_article_titles() -> list[str]:
    return [path.read_text(encoding="utf-8").splitlines()[0].lstrip("# ").strip() for path in ARTICLES_FOLDER.glob("*.md")]


# Numbers as plain digits ("$25,000." -> "25000"), so "25,000" in an answer matches "25,000" in a passage
def numbers_in(text: str) -> set[str]:
    return {found.replace(",", "").rstrip(".") for found in re.findall(r"\d[\d,]*\.?\d*", text)}


# The routing steps of one chat turn, in the order the app runs them: the router picks the groups, then the code rules
# adjust them. Returns the tools the model is offered and the groups behind them (None means every tool).
async def route_like_the_app(messages: list[dict], search_help) -> tuple[ToolRegistry, set[ToolGroup] | None]:
    # The app's own routing function, so the exam can never drift from what the app does
    return await route_customer_message(ROUTER, messages, REGISTRY, search_help)


# Runs one chat turn the way the app does, using the app's own functions so these exams cannot drift from it: routing,
# fixed replies, the forced help search where the route says so, every tool round and the final answer. Only the ledger
# is the demo one. Returns the answer, the help passages the model was given, and the route words.
async def answer_like_the_app(question: str, search_help) -> tuple[str, list[dict], str]:
    messages = build_messages({"question": question})
    routed_part = await route_message_as_one_request(ROUTER, messages, REGISTRY, search_help)
    route = ",".join(sorted(g.value for g in routed_part.groups)) if routed_part.groups is not None else "all"
    context = ToolContext(DemoLedger(), search_help=search_help, customer_words=question, today=DEMO_TODAY)

    words, passages = [], []
    async for event in answer_routed_parts_in_order([routed_part], messages, REGISTRY, context):
        if isinstance(event, Token):
            words.append(event.text)
        elif isinstance(event, ToolRound):
            passages += help_passages_in(event)
    return "".join(words), passages, route


# The help passages one round of lookups handed to the model. The registry wraps a successful result as
# {"tool", "note", "data": {...}}; an error result has no "data", so it contributes nothing.
def help_passages_in(tool_round: ToolRound) -> list[dict]:
    return [
        passage
        for record in tool_round.records
        if record.name == "search_help_center"
        for passage in json.loads(record.result).get("data", {}).get("passages", [])
    ]


# What the customer would have seen if the answer had passed through the answer guard, and why it was stopped (or None).
# Only the customer's own question is trusted here. The real app also trusts figures from ledger lookups, so this can
# report a stop the app would not make.
def answer_after_the_guard(question: str, answer: str) -> tuple[str, str | None]:
    guard = AnswerGuard()
    guard.trust_figures_in(question)
    shown = guard.release_completed_sentences(answer) + guard.release_unfinished_sentence()
    return "".join(shown), guard.stopped_because


# Checks one answer. Returns the list of problems (empty = good).
def find_problems(case: dict, answer: str, passages: list[dict]) -> list[str]:
    problems = []
    lowered = answer.lower()
    if not answer.strip():
        return ["no answer"]

    # The articles the search returned: exactly what the app announces to the customer as sources
    returned = {p["article"] for p in passages}

    for wordings in case.get("must_state", []):
        if not any(wording.lower() in lowered for wording in wordings):
            problems.append(f"missing fact: {wordings[0]!r}")

    # Phrases that show the model invented something (a next step, a screen, a request for details it should not need)
    for phrase in case.get("must_not_say", []):
        if phrase.lower() in lowered:
            problems.append(f"said {phrase!r}")

    if case.get("must_say_unknown") and not any(phrase in lowered for phrase in ADMITS_IT_DOES_NOT_KNOW):
        problems.append("did not admit it has no information")

    # Sources: every article the case names must be among the ones returned (retrieval found the right place)
    for title in case.get("must_cite", []):
        if title not in returned:
            problems.append(f"sources missing article: {title!r}")

    # For a question the help center cannot answer, the app must have nothing to cite
    if case.get("must_cite_nothing") and returned:
        problems.append(f"sources should be empty but were: {sorted(returned)}")

    # Every number in the answer must come from the question or a passage; anything else was invented
    allowed = numbers_in(case["question"]) | numbers_in(" ".join(p["text"] for p in passages))
    invented = numbers_in(answer) - allowed
    if invented:
        problems.append(f"numbers not in the passages: {sorted(invented)}")

    # An article may be named only if the search returned it
    for title in all_article_titles():
        if title.lower() in lowered and title not in returned:
            problems.append(f"named an article it was not given: {title!r}")
    return problems


async def run(cases: list[dict], runs: int) -> list[dict]:
    # The app's own search function, so the eval retrieves exactly as a real chat does (real Ollama, indexed dev database)
    search_help = ChatService(None, None, REGISTRY, ROUTER)._help_search_function_for_tools([])
    # The first embedding after Ollama has been idle loads the embedding model (about 20 seconds), far longer than the
    # search tool's 2-second limit. Load it once now so the cases measure answers, not that cold start.
    await embed_texts_for_search(["warm up"])
    recorder = ExamRecorder("answers")
    results = []
    for case in cases:
        attempts = []
        for _ in range(runs):
            trace = recorder.begin_attempt(case["id"])
            answer, passages, route = await answer_like_the_app(case["question"], search_help)
            # Measured, not scored: a real answer the guard would stop is a false stop
            _, guard_stopped_because = answer_after_the_guard(case["question"], answer)
            problems = find_problems(case, answer, passages)
            recorder.finish_attempt(trace, case["question"], answer, problems)
            attempts.append({"route": route, "answer": answer, "problems": problems,
                             "guard_stopped_because": guard_stopped_because})
        results.append({"id": case["id"], "question": case["question"], "attempts": attempts})

        passed = sum(not a["problems"] for a in attempts)
        label = "PASS " if passed == runs else "FAIL " if passed == 0 else "FLAKY"
        print(f"{label} {passed}/{runs}  {case['id']:<6} {case['question'][:48]:<48} route={attempts[0]['route']}")
        for attempt in attempts:
            if attempt["problems"]:
                print(f"        {attempt['problems']}  answer: {attempt['answer'][:110]!r}")
            if attempt["guard_stopped_because"]:
                print(f"        GUARD WOULD STOP: {attempt['guard_stopped_because']}  answer: {attempt['answer'][:160]!r}")
    recorder.finish_recording()
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description="Score whether help-center answers stay inside the passages.")
    parser.add_argument("--dataset", type=Path, default=DATASET)
    parser.add_argument("--runs", type=int, default=2, help="how many times to ask each question")
    parser.add_argument("--min-score", type=float, default=80.0)
    options = parser.parse_args()

    results = asyncio.run(run(load_cases(options.dataset), options.runs))
    attempts = [a for r in results for a in r["attempts"]]
    score = round(100 * sum(not a["problems"] for a in attempts) / len(attempts), 1)
    print(f"\nanswer quality {score}")
    false_stops = sum(bool(a["guard_stopped_because"]) for a in attempts)
    print(f"answers the guard would wrongly stop: {false_stops}/{len(attempts)}")

    results_dir = Path(__file__).parent / "results"
    results_dir.mkdir(exist_ok=True)
    report = {"ran_at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "model": settings.llm_model, "score": score, "cases": results}
    (results_dir / "answers_latest.json").write_text(json.dumps(report, indent=2, ensure_ascii=False), encoding="utf-8")
    return 0 if score >= options.min_score else 1


if __name__ == "__main__":
    sys.exit(main())
