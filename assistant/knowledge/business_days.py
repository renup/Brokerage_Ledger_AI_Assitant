from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import holidays

# Markets and bank cut-offs run on US Eastern time, so "today" is the date there, wherever the server is
MARKET_TIME_ZONE = ZoneInfo("America/New_York")

# The NYSE calendar from the holidays package. It adds each year's dates as they are asked for, so it never goes stale
MARKET_HOLIDAYS = holidays.NYSE()


def market_today() -> date:
    return datetime.now(MARKET_TIME_ZONE).date()


# The date that is "business_days" working days after "start". Working days are Monday to Friday.
# Weekends and NYSE market holidays are skipped.
# If start is itself on a weekend, counting begins with the next Monday.
def add_business_days(start: date, business_days: int) -> date:
    current = start
    remaining = business_days
    while remaining > 0:
        # Step forward one calendar day
        current += timedelta(days=1)
        # weekday() is 0 for Monday up to 6 for Sunday, so 5 and 6 are the weekend
        if current.weekday() < 5 and current not in MARKET_HOLIDAYS:
            remaining -= 1
    return current
