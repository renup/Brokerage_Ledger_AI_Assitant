import json
from collections.abc import AsyncIterator
from contextlib import nullcontext
from dataclasses import dataclass

import httpx

from assistant.config import settings
from assistant.services.tracing import STEP_INPUT, STEP_OUTPUT, current_turn


# One tool the model asked us to run. "arguments" is the JSON text the model wrote.
@dataclass(frozen=True)
class ToolCall:
    id: str
    name: str
    arguments: str


# The message that records "the assistant asked for these lookups". "calls" is a list of
# (id, name, arguments) triples. Used by the agent loop and when replaying saved history,
# so the shape is written in one place only.
def tool_request_message(calls) -> dict:
    return {
        "role": "assistant",
        "content": "",
        "tool_calls": [
            {"id": call_id, "type": "function", "function": {"name": name, "arguments": arguments}}
            for call_id, name, arguments in calls
        ],
    }


# The message that hands one lookup result back to the model, tied to the request it answers
def tool_result_message(call_id: str, content: str) -> dict:
    return {"role": "tool", "tool_call_id": call_id, "content": content}


# The one place we talk to the model. An async generator: each "yield" hands something to the
# caller immediately, instead of waiting for the whole reply. It yields two kinds of thing:
#   - a str: the next bit of the answer in words
#   - a ToolCall: the model is asking us to run a tool
# "messages" is the conversation as a list of {"role": ..., "content": ...} dicts (as in the
# tokenizer notebook). "tools" is the list of tool definitions the model may use; leave it out
# and the model can only answer in words.
async def stream_turn(messages: list[dict], tools: list[dict] | None = None, purpose: str = "other") -> AsyncIterator[str | ToolCall]:
    # The request body in the OpenAI-style format that Ollama understands
    payload = {
        "model": settings.llm_model,
        "messages": messages,
        "temperature": settings.llm_temperature,
        # Cap on the reply length, in tokens (from 4.1)
        "max_tokens": settings.llm_max_tokens,
        # Ask the server to send the reply in pieces as they are generated
        "stream": True,
        # Ask for the token counts in one extra chunk at the end
        "stream_options": {"include_usage": True},
    }
    # Only offer tools when we pass some. Leaving the key out means "answer in words only".
    if tools:
        payload["tools"] = tools

    # OpenAI-style APIs expect the key in this header. Ollama ignores the value.
    headers = {"Authorization": f"Bearer {settings.llm_api_key}"}

    # Time this call as a step of the current turn. Outside a chat turn there is no trace, and "facts" is a throwaway.
    trace = current_turn.get()
    step = trace.timed_step(f"model:{purpose}") if trace else nullcontext({})
    with step as facts:
        # "gen_ai." names are OpenTelemetry's standard names for model calls; "app." ones are our own
        facts["gen_ai.request.model"] = settings.llm_model
        # The prompt and reply go to Langfuse only when switched on. Our own tables drop these two either way.
        sends_text = trace is not None and trace.sends_message_text
        if sends_text:
            facts[STEP_INPUT] = json.dumps(messages)
        # Timeout: wait up to 10s to connect, but up to 120s for data, because the first
        # token can be slow while the model loads into memory.
        async with httpx.AsyncClient(timeout=httpx.Timeout(10.0, read=120.0)) as client:
            # client.stream keeps the connection open and lets us read the body as it arrives
            async with client.stream(
                "POST", f"{settings.llm_base_url}/chat/completions", json=payload, headers=headers
            ) as response:
                # Turn an HTTP error (model not found, server error) into an exception
                response.raise_for_status()
                # The reply is SSE: one "data: {...}" line per piece
                async for line in response.aiter_lines():
                    # Skip blank separator lines
                    if not line.startswith("data: "):
                        continue
                    data = line[len("data: "):]
                    # The server sends "data: [DONE]" as its final line
                    if data == "[DONE]":
                        break
                    # Each chunk holds a small "delta": the next bit of text and/or tool calls
                    chunk = json.loads(data)
                    # The counts arrive once, near the end
                    if chunk.get("usage"):
                        facts["gen_ai.usage.input_tokens"] = chunk["usage"]["prompt_tokens"]
                        facts["gen_ai.usage.output_tokens"] = chunk["usage"]["completion_tokens"]
                        # Prompt tokens the model reused instead of reading again
                        facts["app.cached_input_tokens"] = (chunk["usage"].get("prompt_tokens_details") or {}).get("cached_tokens", 0)
                        # Only Ollama sends this: milliseconds spent reading the prompt
                        facts["app.prompt_read_ms"] = round((chunk.get("timings") or {}).get("prompt_ms", 0))
                    # The counts chunk has no choices, so there is no text in it
                    if not chunk["choices"]:
                        continue
                    delta = chunk["choices"][0]["delta"]
                    # Some chunks (the first, the last) carry no text, so skip them
                    if delta.get("content"):
                        if sends_text:
                            facts[STEP_OUTPUT] = facts.get(STEP_OUTPUT, "") + delta["content"]
                        yield delta["content"]
                    # Ollama sends each tool call complete in one chunk. (Some other providers
                    # stream the arguments in fragments; we would need to stitch those together.)
                    for call in delta.get("tool_calls") or []:
                        function = call["function"]
                        if sends_text:
                            facts[STEP_OUTPUT] = facts.get(STEP_OUTPUT, "") + f"{function['name']}({function['arguments']})"
                        yield ToolCall(id=call["id"], name=function["name"], arguments=function["arguments"])

