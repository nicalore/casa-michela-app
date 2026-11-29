from typing import Final

from pydantic import BaseModel, Field

_MAX_AMOUNT_CENTS: Final[int] = 10_000_000


# One annual fee as enrolling asks it: always paid there and then.
class WizardFeeData(BaseModel):
    amount_cents: int = Field(..., gt=0, le=_MAX_AMOUNT_CENTS)


class WizardFeesData(BaseModel):
    membership: WizardFeeData
    insurance: WizardFeeData
