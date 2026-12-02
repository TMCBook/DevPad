from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends
from sqlalchemy import create_engine, event, inspect, text
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.config import DATABASE_URL

_is_sqlite = DATABASE_URL.startswith("sqlite")
_engine_kwargs = {}
if _is_sqlite:
    _engine_kwargs["connect_args"] = {"check_same_thread": False}
    if DATABASE_URL in ("sqlite://", "sqlite:///:memory:"):
        # One shared connection, so an in-memory database (used by tests) survives across sessions.
        _engine_kwargs["poolclass"] = StaticPool

engine = create_engine(DATABASE_URL, **_engine_kwargs)

if _is_sqlite:
    @event.listens_for(engine, "connect")
    def _enable_foreign_keys(dbapi_conn, _):
        dbapi_conn.execute("PRAGMA foreign_keys=ON")

SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


def get_db() -> Iterator[Session]:
    """FastAPI dependency: one session per request, committed if the handler succeeds."""
    db = SessionLocal()
    try:
        yield db
        db.commit()
    except Exception:
        db.rollback()
        raise
    finally:
        db.close()


DB = Annotated[Session, Depends(get_db)]


# Columns added after the first release. create_all() makes new tables but never changes existing ones, so these are
# added here on startup until the project moves to Alembic migrations.
_ADDED_COLUMNS = {
    "cells": {"frame": "JSON"},
}


def add_missing_columns(bind=engine) -> None:
    names = inspect(bind).get_table_names()
    with bind.begin() as conn:
        for table, columns in _ADDED_COLUMNS.items():
            if table not in names:
                continue
            have = {c["name"] for c in inspect(conn).get_columns(table)}
            for column, sql_type in columns.items():
                if column not in have:
                    conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {sql_type}"))
