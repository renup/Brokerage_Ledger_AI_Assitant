from typing import Literal
import re

from pydantic import Field

from assistant.tools.base import Tool, ToolArgs, ToolContext, ToolGroup

# The words that name each kind of account. "IRA" on its own is not here: it could mean either kind.
ACCOUNT_TYPE_WORDS = {
    "roth_ira": ("roth",),
    "traditional_ira": ("traditional",),
    "individual": ("individual", "taxable"),
}

# Notice: no customer id. The caller's token decides whose accounts are checked.
class WithdrawalEligibilityArgs(ToolArgs):
    # gt=0 makes validation reject zero and negatives before any request is made
    amount: float = Field(
        gt=0,
        description="The withdrawal amount in dollars, exactly as the customer said it. "
        "For example 500 for 'five hundred dollars'.",
    )
    # None means "check every account", which is right when the customer did not name one
    account_type: Literal["individual", "roth_ira", "traditional_ira"] | None = Field(
        default=None,
        description="Only set this if the customer names a type of account. Leave it out to check all their accounts.",
    )


# Read-only: asks ledger-core whether the withdrawal WOULD be allowed. Nothing is requested or changed.
async def check_withdrawal_eligibility(context: ToolContext, args: WithdrawalEligibilityArgs):
    account_type = args.account_type
    # The account is decided by the customer's words, not by the model: the model used to leave it out and then call
    # the one account it got back a "Roth IRA". Skipped where customer_words is not wired (None): the model's choice stands, as in evals.
    if context.customer_words is not None:
        account_type = account_type_the_customer_names(context.customer_words)
            
    accounts = await context.ledger.withdrawal_eligibility(args.amount, account_type)
    # An empty list means the customer has no account of that kind. Left bare, the model reads it as "nothing to report"
    # and invents an answer, so the result says so in words.
    if not accounts:
        kind = account_type.replace("_", " ") if account_type else "matching"
        return {"accounts": [], "note": f"The customer has no {kind} account, so nothing can be withdrawn from one. Tell them so. Do not describe any other account as theirs."}
    return accounts

# Reads the NEWEST message that names an account, so an older topic does not override the latest question.
# A message with no account name falls through to the one before it ("what about 2000 instead" keeps the Roth IRA).
# Two kinds in one message means no single account is meant, so None, which checks them all.
def account_type_the_customer_names(customer_words: str) -> str | None:
    for line in reversed(customer_words.lower().splitlines()):
        named = [kind for kind, words in ACCOUNT_TYPE_WORDS.items()
                 if any(re.search(rf"\b{word}\b", line) for word in words)]
        if len(named) == 1:
            return named[0]
        if len(named) > 1:
            return None
    return None


TOOLS = [
    Tool(
        name="check_withdrawal_eligibility",
        description="Check whether the customer could withdraw a SPECIFIC amount right now, per account, with the reasons "
        "if not and how much is available. Only use when the customer states an amount, such as 'can I withdraw $500'. "
        "For questions about balances or cash with no amount, use get_accounts instead. "
        "It only checks; it does not start a withdrawal. "
        "Each account in the result also shows its cash balance now and its balance after this withdrawal, "
        "so a question like 'can I withdraw $500 and what will I have left' needs only this tool.",
        args_model=WithdrawalEligibilityArgs,
        run=check_withdrawal_eligibility,
        groups=frozenset({ToolGroup.ACCOUNT_DATA}),
    ),
]
