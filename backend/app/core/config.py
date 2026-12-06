from pathlib import Path
from typing import Final

from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy.engine import URL, make_url

_BACKEND_DIR: Final[Path] = Path(__file__).resolve().parents[2]
_ENV_FILE: Final[Path] = _BACKEND_DIR / ".env"

_REQUIRED_DATABASE_FIELDS: Final[tuple[str, ...]] = (
    "postgres_host",
    "postgres_port",
    "postgres_db",
    "postgres_user",
    "postgres_password",
)


def _anchored(file: str | None) -> Path | None:
    if not file:
        return None

    path = Path(file)

    return path if path.is_absolute() else _BACKEND_DIR / path


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=_ENV_FILE,
        extra="ignore",
    )

    app_name: str = "Casa Michela API"
    environment: str = "development"
    debug: bool = False
    sql_echo: bool = False
    cors_origins: str = "http://localhost:3000"

    database_url: str | None = None
    postgres_host: str | None = None
    postgres_port: int | None = None
    postgres_db: str | None = None
    postgres_user: str | None = None
    postgres_password: str | None = None

    jwt_access_secret: str = "CHANGE_ME_ACCESS"
    jwt_refresh_secret: str = "CHANGE_ME_REFRESH"
    jwt_algorithm: str = "HS256"
    access_token_expire_minutes: int = 15
    refresh_token_expire_days: int = 30
    # Grace for a just-rotated token: the reply carrying its successor may be lost.
    refresh_token_grace_seconds: int = 120
    max_failed_login_attempts: int = 5
    failed_login_reset_minutes: int = 30
    account_lock_minutes: int = 20

    resend_api_key: str | None = None
    frontend_url: str = "http://localhost:3000"
    # Store pages of the mobile app; the welcome email names only those set.
    app_store_url: str | None = None
    play_store_url: str | None = None

    # Web push; scripts/generate_vapid_keys.py prints a pair. Unset, browsers get none.
    vapid_public_key: str | None = None
    vapid_private_key: str | None = None
    vapid_subject: str = "mailto:associazione.casamichela@gmail.com"

    # The Firebase service account's JSON key, for pushes to the Android app.
    fcm_credentials_file: str | None = None

    # Apple's .p8 push key with its team and key ids. Unset, iPhones and iPads get none.
    apns_team_id: str | None = None
    apns_key_id: str | None = None
    apns_key_file: str | None = None
    # The iOS app's bundle id, which every push to it is addressed to.
    apns_topic: str = "it.casamichela.app"

    # Stripe's secret key and the signing secret of its webhook. Unset, families
    # cannot pay in the app.
    stripe_secret_key: str | None = None
    stripe_webhook_secret: str | None = None

    audit_log_path: str = "logs/audit_{date}.log"

    # Automatic calendar: seconds the solver may take, cores it may use (0: all),
    # and weights and gap limits that replace the model's own, by name, as JSON.
    calendar_generation_seconds: int = 600
    calendar_generation_workers: int = 0
    calendar_generation_weights: dict[str, float] = {}
    calendar_generation_limits: dict[str, int] = {}

    # Off while the legal documents are drafts; on, whoever has not accepted is asked.
    terms_acceptance_enabled: bool = False

    @property
    def cors_origins_list(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",")]

    # Anchored to the backend package, not to the server's working directory.
    @property
    def audit_log_template(self) -> Path:
        path = Path(self.audit_log_path)

        return path if path.is_absolute() else _BACKEND_DIR / path

    # Anchored to the backend package, like the audit log.
    @property
    def fcm_credentials_path(self) -> Path | None:
        return _anchored(self.fcm_credentials_file)

    @property
    def apns_key_path(self) -> Path | None:
        return _anchored(self.apns_key_file)

    def sqlalchemy_database_url(self, drivername: str) -> str:
        # A full database_url beats the postgres_* fields; only its driver is replaced.
        if self.database_url:
            return (
                make_url(self.database_url)
                .set(drivername=drivername)
                .render_as_string(hide_password=False)
            )

        missing = [
            name for name in _REQUIRED_DATABASE_FIELDS if getattr(self, name) is None
        ]

        if missing:
            raise ValueError(
                "Configurazione del database mancante: "
                f"{', '.join(missing)} oppure database_url"
            )

        return URL.create(
            drivername=drivername,
            username=self.postgres_user,
            password=self.postgres_password,
            host=self.postgres_host,
            port=self.postgres_port,
            database=self.postgres_db,
        ).render_as_string(hide_password=False)

    @property
    def async_database_url(self) -> str:
        return self.sqlalchemy_database_url("postgresql+asyncpg")

    @property
    def sync_database_url(self) -> str:
        return self.sqlalchemy_database_url("postgresql+psycopg")


settings = Settings()