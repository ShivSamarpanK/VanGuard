"""VanGuard configuration, loaded from environment variables / a local .env file.

Secrets (database password, SECRET_KEY) live only in .env, which is never
committed. See .env.example for the expected keys.
"""

import os

from dotenv import load_dotenv

load_dotenv()


class ConfigError(RuntimeError):
    """Raised when required configuration is missing or unsafe."""


def _required(name):
    value = os.environ.get(name, "").strip()
    if not value:
        raise ConfigError(f"Missing required setting {name} (see .env.example)")
    return value


class Config:
    """Settings read once at start-up."""

    def __init__(self):
        self.DB_HOST = os.environ.get("VANGUARD_DB_HOST", "localhost").strip()
        self.DB_PORT = int(os.environ.get("VANGUARD_DB_PORT", "5432"))
        self.DB_NAME = _required("VANGUARD_DB_NAME")
        self.DB_USER = _required("VANGUARD_DB_USER")
        self.DB_PASSWORD = _required("VANGUARD_DB_PASSWORD")
        self.SECRET_KEY = _required("VANGUARD_SECRET_KEY")

        # Flask must use the restricted runtime role, never an admin account
        # (Section 2: "Do not use PostgreSQL postgres superuser credentials").
        if self.DB_USER.lower() in ("postgres", "vanguard_owner"):
            raise ConfigError(f"Refusing to run as database user {self.DB_USER!r}; use the vanguard_app role")

        # Session cookie settings (the session holds only the CSRF token).
        self.SESSION_COOKIE_HTTPONLY = True
        self.SESSION_COOKIE_SAMESITE = "Lax"

    def conninfo(self):
        """Keyword arguments for psycopg.connect()."""
        return {
            "host": self.DB_HOST,
            "port": self.DB_PORT,
            "dbname": self.DB_NAME,
            "user": self.DB_USER,
            "password": self.DB_PASSWORD,
            "application_name": "vanguard_flask",
        }
