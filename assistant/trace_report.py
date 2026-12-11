import argparse
from datetime import datetime, timedelta, timezone

from sqlmodel import Session

from assistant.database import engine
from assistant.repositories.traces import TraceRepository


# Prints how the assistant has been performing: time per step, how turns ended, and the thumbs-down rate.
# Run:  uv run python -m assistant.trace_report --hours 24
def print_report(hours: int) -> None:
    since = datetime.now(timezone.utc) - timedelta(hours=hours)
    with Session(engine) as db:
        traces = TraceRepository(db)
        timings = traces.timing_by_step(since)
        outcomes = traces.outcome_counts(since)
        rated, down = traces.thumbs_since(since)

    print(f"Last {hours} hours\n")
    print(f"{'step':<28}{'turns':>6}{'median ms':>11}{'p95 ms':>9}{'worst ms':>10}")
    for name, how_many, median_ms, p95_ms, worst_ms in timings:
        print(f"{name:<28}{how_many:>6}{median_ms:>11.0f}{p95_ms:>9.0f}{worst_ms:>10}")
    print("\nHow turns ended:", ", ".join(f"{outcome} {count}" for outcome, count in outcomes) or "no turns")
    print(f"Thumbs down: {down} of {rated} rated replies" + (f" ({down / rated:.0%})" if rated else ""))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Summarise recent turn traces")
    parser.add_argument("--hours", type=int, default=24)
    print_report(parser.parse_args().hours)