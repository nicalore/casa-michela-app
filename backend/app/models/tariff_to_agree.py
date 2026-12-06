from datetime import date, datetime

from sqlalchemy import Date, DateTime, ForeignKey, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.db.base import Base


# A pupil back among the collaborators by a booking: the rate is to be agreed, and
# the hours from since on have no price until an administrator sets it.
class TariffToAgree(Base):
    __tablename__ = "tariffs_to_agree"

    student_tax_code: Mapped[str] = mapped_column(
        String(16),
        ForeignKey("students.tax_code", ondelete="CASCADE", onupdate="CASCADE"),
        primary_key=True,
    )

    since: Mapped[date] = mapped_column(Date, nullable=False)

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
    )
