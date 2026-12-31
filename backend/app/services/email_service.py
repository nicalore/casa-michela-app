import base64
import logging
from collections.abc import Sequence
from typing import Final

import resend

from app.core import fake_today
from app.core.config import settings
from app.core.i18n import tr_for
from app.core.storage import EMAIL_LOGO

resend.api_key = settings.resend_api_key

_logger = logging.getLogger("email")

SENDER: Final[str] = "Associazione Casa Michela <supporto@app.casamichela.it>"

# The association's mailbox: replies, and reports nobody is there to receive.
CONTACT_ADDRESS: Final[str] = "nicolo.calore@casamichela.it"

GREETING: Final[str] = "Ciao,"
_ENGLISH_GREETING: Final[str] = "Hi,"

LOGO_CONTENT_ID: Final[str] = "logo"

# Inline, not linked: opening an email sends the reader's IP to no server.
LOGO_ATTACHMENT: Final[resend.Attachment] = {
    "content": base64.b64encode(EMAIL_LOGO.read_bytes()).decode(),
    "filename": "logo.png",
    "content_type": "image/png",
    "content_id": LOGO_CONTENT_ID,
}

# App theme colours hand-copied: an email cannot read the theme.
INK: Final[str] = "#123A5E"
TEAL: Final[str] = "#0B6478"
PAPER: Final[str] = "#F5FAF9"
LINE: Final[str] = "#DDE8E6"
MUTED: Final[str] = "#5B7280"
BODY: Final[str] = "#122438"

# Inline styles: email clients guarantee nothing more.
_TEMPLATE: Final[str] = """
<div style="margin: 0; padding: 32px 16px; background-color: {paper};
            font-family: -apple-system, 'Segoe UI', Helvetica, Arial, sans-serif;">
    <div style="max-width: 600px; margin: 0 auto; background-color: #ffffff;
                border-radius: 28px; border: 1px solid {line};
                padding: 40px 40px 32px 40px; color: {body}; line-height: 1.6;">
        <div style="text-align: center; margin-bottom: 28px;">
            <img src="cid:{logo_content_id}" alt="Associazione Casa Michela" style="width: 96px; height: auto;" />
            <p style="margin: 14px 0 0 0; color: {muted}; font-size: 11px;
                      font-weight: 600; letter-spacing: 1.4px; text-transform: uppercase;">
                Associazione Casa Michela
            </p>
        </div>
        <h2 style="margin: 0 0 20px 0; color: {ink}; font-size: {heading_size}px;
                   font-weight: 700; line-height: 1.25;"> {heading} </h2>
        {greeting_html}
        {body_html}
        {signature_html}
    </div>
</div>
"""

_SIGNATURE: Final[str] = f"""
        <p style="margin: 28px 0 0 0; padding-top: 24px; border-top: 1px solid {LINE};
                  color: {MUTED}; font-size: 14px;">
            {{farewell}}
            <strong style="color: {INK};">Associazione Casa Michela</strong>
        </p>
"""

# With no farewell, where "A presto" would jar.
BARE_SIGNATURE: Final[str] = _SIGNATURE.format(farewell="")


# The plain greeting in the recipient's language; None is Italian.
def greeting_for(language: str | None) -> str:
    return tr_for(language, GREETING, _ENGLISH_GREETING)


def _signature_for(language: str | None) -> str:
    farewell = tr_for(language, "A presto,", "See you soon,")

    return _SIGNATURE.format(farewell=f"{farewell}<br>")


# An empty greeting leaves no blank paragraph: a notice opens with its own words.
def _greeting_html(greeting: str) -> str:
    if not greeting:
        return ""

    return f'<p style="margin: 0 0 14px 0;">{greeting}</p>'


# Raises whatever Resend raises: the caller decides whether a lost email matters.
def send_email(
    recipient: str,
    subject: str,
    heading: str,
    body: str,
    reply_to: str | None = CONTACT_ADDRESS,
    greeting: str | None = None,
    attachments: Sequence[resend.Attachment] = (),
    idempotency_key: str | None = None,
    signature: str | None = None,
    heading_size: int = 24,
    language: str | None = None,
) -> None:
    if fake_today.ACTIVE:
        _logger.info("FAKE_TODAY: email kept home")

        return

    # Unset greeting and signature are the plain ones, in the recipient's language.
    if greeting is None:
        greeting = greeting_for(language)

    if signature is None:
        signature = _signature_for(language)

    params: resend.Emails.SendParams = {
        "from": SENDER,
        "to": recipient,
        "subject": subject,
        "html": _TEMPLATE.format(
            logo_content_id=LOGO_CONTENT_ID,
            heading=heading,
            heading_size=heading_size,
            greeting_html=_greeting_html(greeting),
            body_html=body,
            signature_html=signature,
            paper=PAPER,
            line=LINE,
            ink=INK,
            muted=MUTED,
            body=BODY,
        ),
        "attachments": [LOGO_ATTACHMENT, *attachments],
    }

    # None leaves the header out: replies go back to the sender's address.
    if reply_to is not None:
        params["reply_to"] = reply_to

    if idempotency_key is None:
        resend.Emails.send(params)
    else:
        resend.Emails.send(params, {"idempotency_key": idempotency_key})
