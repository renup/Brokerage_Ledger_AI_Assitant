import re
from datetime import date

from assistant.tools.base import NoArgs, Tool, ToolContext, ToolGroup

# A tax year written out in the customer's words: 2025, not 12025 or a phone number
YEAR_IN_WORDS = re.compile(r"(?<!\d)(20\d\d)(?!\d)")


# The tax year the customer means, worked out in code, or None for every year. The model is not given a year to choose:
# with no date it once asked for 2023 when the customer said "this year", and then repeated 2023 in its answer, and
# putting today's date in the system prompt made a safety exam worse. Order of trust: a year the customer typed
# (only if they typed exactly one), then "last year" and "this year" from today's date, otherwise every year.
# The words cover the whole conversation, so an earlier "this year" is still read as one.
def year_the_customer_means(words: str, today: date) -> int | None:
    typed_years = set(YEAR_IN_WORDS.findall(words))
    if len(typed_years) == 1:
        return int(typed_years.pop())
    lowered = words.lower()
    if "last year" in lowered:
        return today.year - 1
    if "this year" in lowered:
        return today.year
    return None


async def get_tax_documents(context: ToolContext, args: NoArgs):
    # Skipped where customer_words is not wired (None): every year is returned
    year = year_the_customer_means(context.customer_words, context.today) if context.customer_words is not None else None
    return await context.ledger.tax_documents(year)


TOOLS = [
    Tool(
        name="get_tax_documents",
        description="List the customer's own tax forms (such as 1099 or 5498) with the tax year, status "
        "and where to download them. Use for questions about whether a form is ready, which forms they have, "
        "or where to find one. Do not use for general tax advice or how to file.",
        args_model=NoArgs,
        run=get_tax_documents,
        groups=frozenset({ToolGroup.REFERENCE}),
    ),
]
