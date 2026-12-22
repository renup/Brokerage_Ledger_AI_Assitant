import asyncio
import json
from datetime import date, datetime
from zoneinfo import ZoneInfo

from assistant.knowledge import business_days
from assistant.knowledge.business_days import add_business_days
from assistant.tools import ALL_TOOLS
from assistant.tools.registry import ToolRegistry


# 2026-10-30 is a Friday. Three business days later is Wednesday, skipping the weekend.
def test_weekend_is_skipped():
    assert add_business_days(date(2026, 10, 30), 3) == date(2026, 11, 4)


# Starting on a Sunday, one business day later is Monday
def test_start_on_weekend():
    assert add_business_days(date(2026, 11, 1), 1) == date(2026, 11, 2)


# Runs the tool the way the agent does: through the registry. The client is not needed, so None.
def run_tool(arguments: dict) -> dict:
    registry = ToolRegistry(ALL_TOOLS)
    raw = asyncio.run(registry.execute(None, "estimate_arrival", json.dumps(arguments)))
    return json.loads(raw)


def test_tool_returns_arrival_date():
    result = run_tool({"business_days": 3, "start_date": "2026-10-30"})
    assert result["data"]["arrival_date"] == "2026-11-04"


# 0 is outside the allowed 1 to 10, so the registry answers with an error and does not crash
def test_tool_rejects_zero_days():
    assert "error" in run_tool({"business_days": 0})


# 2026-12-24 is a Thursday and the 25th (Christmas) is a market holiday, so one business day later is Monday the 28th
def test_market_holiday_is_skipped():
    assert add_business_days(date(2026, 12, 24), 1) == date(2026, 12, 28)


# 2026-07-03 (Friday) is the observed Independence Day holiday, so a start on the 2nd lands on Monday the 6th
def test_observed_holiday_on_a_weekday_is_skipped():
    assert add_business_days(date(2026, 7, 2), 1) == date(2026, 7, 6)


# 11 pm Pacific on Dec 21 is 2 am Eastern on Dec 22, so market "today" is already the 22nd
def test_market_today_uses_eastern_time(monkeypatch):
    class FakeDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 21, 23, 0, tzinfo=ZoneInfo("America/Los_Angeles")).astimezone(tz)

    monkeypatch.setattr(business_days, "datetime", FakeDatetime)
    assert business_days.market_today() == date(2026, 12, 22)


# With no start date the tool counts from the context's date, not the server clock
def test_tool_starts_from_the_context_date():
    from assistant.tools.arrival_estimates import EstimateArrivalArgs, estimate_arrival
    from assistant.tools.base import ToolContext

    context = ToolContext(ledger=None, today=date(2026, 12, 24))
    result = asyncio.run(estimate_arrival(context, EstimateArrivalArgs(business_days=1)))
    assert result["arrival_date"] == "2026-12-28"
