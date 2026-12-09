from fastapi import Request

from app.core.client_device import FORM_FACTOR_HEADER, describe_client


# Behind nginx, ProxyHeadersMiddleware (main.py) sets this from X-Forwarded-For.
def resolve_ip(request: Request) -> str:
    return request.client.host if request.client else ""


# As the sessions list names it: "Chrome su Windows", "App iOS".
def resolve_device(request: Request) -> str:
    device = describe_client(
        request.headers.get("user-agent"),
        request.headers.get(FORM_FACTOR_HEADER),
    )

    return device.name or ""
