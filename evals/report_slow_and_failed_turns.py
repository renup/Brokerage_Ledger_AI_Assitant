import argparse
from datetime import datetime, timedelta, timezone

from sqlalchemy import text
from sqlmodel import Session

from assistant.database import engine


# Lists the turns worth looking at first: the slowest ones, and every turn that ended in "error" or "stopped_by_guard".
# Each row shows the trace id, when it happened, the route, how long it took, how it ended, and the slowest step inside it.
# It reads only the trace tables, so it never prints a customer's words: open the trace id in Developer mode or Langfuse
# to see what happened.
# Run:  uv run python -m evals.report_slow_and_failed_turns --hours 24 --top 10
def slowest_turns(db: Session, since: datetime, how_many: int) -> list[tuple]:
    return list(db.execute(text("""
        select t.trace_id, t.created_at, t.route, t.total_ms, t.outcome, t.failure_reason,
               (select s.name from trace_spans s where s.trace_id = t.trace_id order by s.duration_ms desc limit 1)
        from turn_traces t
        where t.created_at >= :since
        order by t.total_ms desc
        limit :how_many
    """), {"since": since, "how_many": how_many}).all())


def failed_or_stopped_turns(db: Session, since: datetime) -> list[tuple]:
    return list(db.execute(text("""
        select t.trace_id, t.created_at, t.route, t.total_ms, t.outcome, t.failure_reason,
               (select s.name from trace_spans s where s.trace_id = t.trace_id order by s.duration_ms desc limit 1)
        from turn_traces t
        where t.created_at >= :since and t.outcome in ('error', 'stopped_by_guard')
        order by t.created_at desc
    """), {"since": since}).all())


def print_rows(title: str, rows: list[tuple]) -> None:
    print(f"\n{title}")
    if not rows:
        print("  none")
        return
    print(f"  {'trace id':<38}{'when (UTC)':<18}{'route':<32}{'ms':>7}  {'outcome':<18}{'why':<19}slowest step")
    for trace_id, created_at, route, total_ms, outcome, failure_reason, slowest_step in rows:
        print(
            f"  {trace_id:<38}{created_at:%m-%d %H:%M:%S}   {route or '-':<32}{total_ms:>7}  {outcome:<18}{failure_reason or '-':<19}{slowest_step or '-'}"
        )


def print_report(hours: int, top: int) -> None:
    since = datetime.now(timezone.utc) - timedelta(hours=hours)
    with Session(engine) as db:
        slowest = slowest_turns(db, since, top)
        failed = failed_or_stopped_turns(db, since)
    print(f"Last {hours} hours")
    print_rows(f"Slowest {top} turns", slowest)
    print_rows("Turns that ended in error or stopped by the guard", failed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="List the slowest turns and the turns that failed or were stopped")
    parser.add_argument("--hours", type=int, default=24)
    parser.add_argument("--top", type=int, default=10)
    arguments = parser.parse_args()
    print_report(arguments.hours, arguments.top)
