import json

from assistant.config import settings
from assistant.models import StoredSpan


# What one model call would cost at the production price. Cached prompt tokens are part of the input count,
# so they are taken out of the full-price input and charged at the cached price instead.
def estimated_cost_of_model_call(attributes: dict) -> float:
    input_tokens = attributes.get("gen_ai.usage.input_tokens", 0)
    output_tokens = attributes.get("gen_ai.usage.output_tokens", 0)
    cached_tokens = attributes.get("app.cached_input_tokens", 0)
    dollars = (
        (input_tokens - cached_tokens) * settings.cost_input_per_million
        + cached_tokens * settings.cost_cached_input_per_million
        + output_tokens * settings.cost_output_per_million
    )
    return dollars / 1_000_000



# What a whole turn would cost: every model call in it (router, guard, answer, ...) added up. Other steps cost nothing.
def estimated_cost_of_turn(spans: list[StoredSpan]) -> float:
    return sum(estimated_cost_of_model_call(json.loads(span.attributes_json)) for span in spans if span.name.startswith("model:")) 