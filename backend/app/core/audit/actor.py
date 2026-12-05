from typing import Any, Final

import jwt
from fastapi import Request

from app.core.audit.formatting import SESSION_WIDTH
from app.core.audit.rules import ActorSource, AuditActor, AuditRule
from app.db.session import AsyncSessionLocal
from app.repositories.account_repository import AccountRepository

ANONYMOUS_ACTOR: Final[str] = "anonymous"

# Key under which the endpoint dependencies publish the resolved identity.
AUDIT_ACTOR_KEY: Final[str] = "audit_actor"

# Key under which a sign-in publishes the session it opened: no request token names it.
AUDIT_SESSION_KEY: Final[str] = "audit_session"

_BEARER_PREFIX: Final[str] = "Bearer "


# Signature deliberately unverified: the payload only labels audit entries.
def _decode_unverified(token: str) -> dict[str, Any]:
    return jwt.decode(token, options={"verify_signature": False})


def _bearer_token(request: Request) -> str | None:
    authorization = request.headers.get("Authorization")

    if not authorization or not authorization.startswith(_BEARER_PREFIX):
        return None

    return authorization.removeprefix(_BEARER_PREFIX)


def _token_claim(token: str | None, claim: str) -> str | None:
    if not token:
        return None

    try:
        return str(_decode_unverified(token).get(claim, "")) or None

    except Exception:
        return None


def _token_subject(token: str | None) -> str | None:
    return _token_claim(token, "sub")


def state_actor(request: Request) -> AuditActor | None:
    return request.scope.get("state", {}).get(AUDIT_ACTOR_KEY)


# Its own session: the request transaction may already have been rolled back.
async def _tax_code_by_username(username: str) -> str:
    try:
        async with AsyncSessionLocal() as session:
            account = await AccountRepository(session).get_by_username(username)

            return account.tax_code if account else username

    except Exception:
        return username


async def _actor_from_body(
    source: ActorSource,
    payload: dict[str, Any],
) -> str | None:
    if source is ActorSource.BODY_USERNAME:
        username = payload.get("username")

        return await _tax_code_by_username(username) if username else None

    if source is ActorSource.BODY_REFRESH_TOKEN:
        return _token_subject(payload.get("refresh_token"))

    return _token_subject(payload.get("token"))


async def resolve_actor(
    request: Request,
    rule: AuditRule,
    payload: dict[str, Any],
) -> str:
    # Preferred over the token: the endpoint verified this one.
    actor = state_actor(request)

    if actor is not None:
        return actor.tax_code

    subject = _token_subject(_bearer_token(request))

    if subject:
        return subject

    if rule.actor_fallback is not None and payload:
        from_body = await _actor_from_body(rule.actor_fallback, payload)

        if from_body:
            return from_body

    return ANONYMOUS_ACTOR


def resolve_role(request: Request) -> str:
    actor = state_actor(request)

    return actor.role if actor else ""


# Its first characters: enough to follow one sign-in, and to find it among the sessions.
def resolve_session(
    request: Request,
    rule: AuditRule,
    payload: dict[str, Any],
) -> str:
    session = request.scope.get("state", {}).get(AUDIT_SESSION_KEY)

    if session is None:
        session = _token_claim(_bearer_token(request), "sid")

    # A refresh carries no bearer: its token is in the body.
    if session is None and rule.actor_fallback is ActorSource.BODY_REFRESH_TOKEN:
        session = _token_claim(payload.get("refresh_token"), "sid")

    return (session or "")[:SESSION_WIDTH]
