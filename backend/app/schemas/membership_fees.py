from typing import Final

from pydantic import BaseModel, Field

MAX_AMOUNT_CENTS: Final[int] = 10_000_000


# One annual fee as enrolling asks it: paid there and then, whole. False is
# refused: older apps may still send it.
class WizardFeeData(BaseModel):
    amount_cents: int = Field(..., gt=0, le=MAX_AMOUNT_CENTS)
    paid: bool = True


class WizardFeesData(BaseModel):
    membership: WizardFeeData
    insurance: WizardFeeData


# ISCRIVI on a person's update: someone on file who is no member yet joins, the
# year's fees paid now and whole; a new pupil's first package or month may be
# bought with them, and paid in part.
class JoiningData(BaseModel):
    fees: WizardFeesData
    first_paid: bool = False
    paid_cents: int | None = Field(None, gt=0, le=MAX_AMOUNT_CENTS)
