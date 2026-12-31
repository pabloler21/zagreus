import subprocess
from uuid import uuid4

import pytest

from server.backup import backup


def test_archive(jobs, tmp_path):
    job = uuid4()
    jobs.enqueue(job)
    snapshot = backup(jobs.dsn, tmp_path)
    sql = subprocess.check_output(["pg_restore", "--data-only", "--file=-", snapshot])
    assert str(job).encode() in sql
    with pytest.raises(ValueError):
        backup("host=remote.invalid", tmp_path)
