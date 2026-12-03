import argparse
import asyncio

from assistant.clients.embeddings import embed_texts_for_search
from assistant.services.agent import Token, ToolRound
from assistant.services.answer_parts import answer_routed_parts_in_order
from assistant.services.chat_service import ChatService
from assistant.services.routed_parts import route_message_as_one_request
from assistant.services.tool_router import ToolRouter, required_calls_for
from assistant.tools import ALL_TOOLS
from assistant.tools.base import ToolContext
from assistant.tools.registry import ToolRegistry
from evals.demo_ledger import DEMO_TODAY, DemoLedger
from evals.run_tool_eval import build_messages


# Runs ONE question through the same path as a real chat, using the app's own functions (routing with all the code rules,
# fixed replies, the forced help search, every tool round), and prints each step: the route, the tools on offer, each
# lookup with its arguments, and the final answer. Only the ledger is the demo one.
# Usage: uv run python -m evals.trace_question "Can I pull out 2500 today and tell me my balance after?"
async def trace(question: str) -> None:
    registry = ToolRegistry(ALL_TOOLS)
    router = ToolRouter()
    # The app's own help search (real articles and judge)
    search_help = ChatService(None, None, registry, router)._help_search_function_for_tools([])
    # Loads the embedding model first, so the help search does not time out
    await embed_texts_for_search(["warm up"])

    messages = build_messages({"question": question})
    routed_part = await route_message_as_one_request(router, messages, registry, search_help)
    groups = routed_part.groups
    print(f"route: {sorted(g.value for g in groups) if groups is not None else 'all (router unsure)'}")
    if routed_part.fixed_sentence:
        print("answered by a fixed reply from code: no lookup, no model answer")
    else:
        offered = registry if groups is None else registry.restricted_to(groups)
        print(f"tools on offer: {offered.tool_names()}")
        print(f"forced by code: {[call.name for call in required_calls_for(groups, messages)]}\n")

    words = []
    context = ToolContext(DemoLedger(), search_help=search_help, customer_words=question, today=DEMO_TODAY)
    async for event in answer_routed_parts_in_order([routed_part], messages, registry, context):
        if isinstance(event, ToolRound):
            for record in event.records:
                print(f"round: {record.name}({record.arguments})")
        elif isinstance(event, Token):
            words.append(event.text)
    print(f"\nanswer: {''.join(words)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Show every step of one question: route, tool rounds, final answer.")
    parser.add_argument("question")
    asyncio.run(trace(parser.parse_args().question))
