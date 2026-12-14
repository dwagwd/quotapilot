"""Age of the Codex credit rate table (Sources/UsageCore/BudgetRates.swift `readDate`): the release check warns when it is old."""
import re
from datetime import date

MAX_AGE_DAYS = 60


def read_date(source_text):
    """The `readDate` of BudgetRates.swift as a string, or None."""
    match = re.search(r'static let readDate = "([^"]*)"', source_text)
    return match.group(1) if match else None


def check(read, today):
    """(problem, warning): a missing, malformed or future date is a problem (fails the check); more than MAX_AGE_DAYS days old is only a warning."""
    try:
        when = date.fromisoformat(read or "")
    except ValueError:
        return f"Rate table readDate {read!r} is not an ISO date (YYYY-MM-DD)", None
    age = (today - when).days
    if age < 0:
        return f"Rate table readDate {read} is in the future", None
    if age > MAX_AGE_DAYS:
        return None, f"The rate table was read {age} days ago ({read}); check the rate card page and update BudgetRates.swift before the release"
    return None, None
