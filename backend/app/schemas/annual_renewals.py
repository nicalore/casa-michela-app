from datetime import date

from pydantic import BaseModel

from app.models.member import PaymentMethodEnum
from app.schemas.member_roles import MemberRole


class RenewalRowResponse(BaseModel):
    tax_code: str
    first_name: str
    last_name: str
    roles: list[MemberRole]
    renewed: bool
    # Renewed: what was paid; else what renewing that year costs.
    membership_cents: int
    insurance_cents: int
    # Both fees are paid together: one day, one method.
    paid_on: date | None
    payment_method: PaymentMethodEnum | None
    payment_method_other: str | None
    # Not renewed, enrolled anew later that year.
    enrolled_again_on: date | None


# Contabilità › «Rinnovi»: whoever was enrolled the year before.
class RenewalsResponse(BaseModel):
    year: int
    # Until its last day a year can be renewed; then it is only read.
    open: bool
    # The last day to renew.
    until: date
    rows: list[RenewalRowResponse]
