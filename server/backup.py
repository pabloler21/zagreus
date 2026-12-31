"""Create one verified local PostgreSQL snapshot per day for the private prototype."""

import os
import subprocess
from datetime import UTC, datetime
from pathlib import Path
from tempfile import TemporaryDirectory

from psycopg.conninfo import conninfo_to_dict


def backup(dsn: str, directory: Path) -> Path:
    params = conninfo_to_dict(dsn)
    if params.get("host") not in ("localhost", "127.0.0.1", "::1"):
        raise ValueError("Only local databases can be backed up")
    env = {k: v for k, v in os.environ.items() if not k.startswith("PG")}
    for key in ("host", "port", "user", "password", "dbname"):
        if key in params:
            env["PG" + ("DATABASE" if key == "dbname" else key.upper())] = params[key]
    directory.mkdir(exist_ok=True, parents=True, mode=0o700)
    target = directory / f"{datetime.now(UTC):%Y-%m-%d}.dump"
    with TemporaryDirectory(dir=directory) as tmp:
        stage = Path(tmp) / "snapshot.dump"
        subprocess.run(
            [
                "pg_dump",
                "--format=custom",
                "--no-password",
                "--table=public.analysis_jobs",
                "--file",
                stage,
            ],
            env=env,
            check=True,
            timeout=120,
        )
        subprocess.run(
            ["pg_restore", "--file", os.devnull, stage], check=True, timeout=120
        )
        stage.replace(target)
    return target


if __name__ == "__main__":
    print(backup(os.environ["ZAGREUS_DATABASE_URL"], Path("out/backups")))
