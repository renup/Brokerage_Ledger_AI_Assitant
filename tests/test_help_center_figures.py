import re
from pathlib import Path

from ledger_core.withdrawal_rules import MAX_SINGLE_WITHDRAWAL_CENTS
from tests.helpers import login_headers

ARTICLES = Path(__file__).parent.parent / "assistant" / "knowledge" / "help_center"
DAVID = "david.kim@example.com"


# Every dollar figure written in an article, as a number: "$25,000" -> 25000, "$0.50" -> 0.5
def dollar_figures_in(article: str) -> set[float]:
    return {float(found.replace(",", "")) for found in re.findall(r"\$([\d,]+(?:\.\d+)?)", (ARTICLES / article).read_text())}


# The help articles repeat figures that really live in ledger-core. If a fee or the limit changes there and the
# article is not edited, the assistant would quote a stale figure. These tests fail the build instead.
def test_the_fees_article_names_every_fee_the_ledger_charges(client):
    # David holds a traditional IRA, so between them the shared fees and the IRA fee are all listed
    fees = client.get("/me/fees", headers=login_headers(client, DAVID)).json()
    article = dollar_figures_in("fees-and-charges.md")
    charged = {fee["amount"] for fee in fees}
    assert charged <= article | {0.0}, f"The ledger charges {charged - article} but the fees article does not say so"


def test_the_fees_article_names_no_fee_the_ledger_does_not_charge(client):
    fees = client.get("/me/fees", headers=login_headers(client, DAVID)).json()
    charged = {fee["amount"] for fee in fees} | {0.0}
    assert dollar_figures_in("fees-and-charges.md") <= charged


# The wire fee is also repeated in the moving-money article and the IRA fee in the retirement article
def test_other_articles_quote_the_same_fees_as_the_ledger(client):
    fees = {fee["name"]: fee["amount"] for fee in client.get("/me/fees", headers=login_headers(client, DAVID)).json()}
    assert fees["Outgoing wire withdrawal"] in dollar_figures_in("moving-money-to-your-bank.md")
    assert fees["IRA annual fee"] in dollar_figures_in("retirement-accounts.md")


def test_the_withdrawal_limit_in_the_article_is_the_ledgers_limit():
    # The article says the limit twice, and every large figure in it must be that limit
    limit = MAX_SINGLE_WITHDRAWAL_CENTS / 100
    large_figures = {figure for figure in dollar_figures_in("moving-money-to-your-bank.md") if figure >= 1000}
    assert large_figures == {limit}
