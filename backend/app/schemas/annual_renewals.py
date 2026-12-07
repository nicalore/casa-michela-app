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
    # Renewed: what was paid; not yet: Associazione › Tariffe's amounts.
    membership_cents: int
    insurance_cents: int
    # Both fees are paid together: one day, one method.
    paid_on: date | None
    payment_method: PaymentMethodEnum | None
    payment_method_other: str | None


# Contabilità › «Rinnovi»: whoever was enrolled last year; no one outside January.
class RenewalsResponse(BaseModel):
    year: int
    open: bool
    # The last day to renew.
    until: date
    rows: list[RenewalRowResponse]
