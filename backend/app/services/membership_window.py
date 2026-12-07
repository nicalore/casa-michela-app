from datetime import date, timedelta
from typing import Any

from sqlalchemy import case
from sqlalchemy.sql.elements import ColumnElement

from app.models.membership import Membership


# The first day a membership no longer counts. Its renewal window runs to the
# deadline the record shows («Rinnovo entro il 31/01»), that day included; a
# revoked one has no window and ends on its own end date.
def lapse_day(end_date: date, renewal_period_days: int) -> date:
    grace = renewal_period_days + 1 if renewal_period_days > 0 else 0

    return end_date + timedelta(days=grace)


# lapse_day in SQL, on the membership row of the query (or an alias of it).
def lapse_day_column(row: Any = Membership) -> ColumnElement[date]:
    return (
        row.end_date
        + row.renewal_period_days
        + case((row.renewal_period_days > 0, 1), else_=0)
    )
