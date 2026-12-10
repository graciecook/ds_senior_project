import base64
import json

import pytest

from difficult_run_pipeline.publish import (
    GITHUB_API,
    LIVE_FILES,
    REPO_DATA_PATH,
    git_blob_sha,
    publish_dashboard_data,
)


REPO = "example-owner/example-repo"
BASE = f"{GITHUB_API}/repos/{REPO}"


class FakeResponse:
    def __init__(self, status_code, body):
        self.status_code = status_code
        self._body = body

    def json(self):
        return self._body

    def raise_for_status(self):
        if self.status_code >= 400:
            raise RuntimeError(f"HTTP {self.status_code}")


class FakeGitHub:
    """Answers the Git Data API calls the publisher makes and records them."""

    def __init__(self, on_github, status_overrides=None):
        self.on_github = on_github  # repository path -> blob sha
        self.status_overrides = status_overrides or {}
        self.calls = []

    def request(self, method, url, headers=None, timeout=None, **kwargs):
        path = url.removeprefix(BASE)
        self.calls.append((method, path, kwargs))
        if (method, path) in self.status_overrides:
            return FakeResponse(self.status_overrides[(method, path)], {})
        if method == "GET" and path == "/git/ref/heads/main":
            return FakeResponse(200, {"object": {"sha": "head-sha"}})
        if method == "GET" and path == "/git/commits/head-sha":
            return FakeResponse(200, {"tree": {"sha": "base-tree-sha"}})
        if method == "GET" and path == f"/contents/{REPO_DATA_PATH}":
            listing = [{"path": p, "sha": s} for p, s in self.on_github.items()]
            return FakeResponse(200, listing)
        if method == "POST" and path == "/git/blobs":
            return FakeResponse(201, {"sha": f"blob-{len(self.calls)}"})
        if method == "POST" and path == "/git/trees":
            return FakeResponse(201, {"sha": "new-tree-sha"})
        if method == "POST" and path == "/git/commits":
            return FakeResponse(201, {"sha": "new-commit-sha"})
        if method == "PATCH" and path == "/git/refs/heads/main":
            return FakeResponse(200, {"object": {"sha": "new-commit-sha"}})
        raise AssertionError(f"unexpected call {method} {path}")


def write_live_files(folder):
    contents = {
        "latest_series.csv": b"t,value\n2026-12-09T12:00Z,1.5\n",
        "latest_meta.json": json.dumps(
            {"extracted_at_utc": "2026-12-09T12:22:43.001258+00:00"}
        ).encode(),
        "pipeline_health.json": b'{"runs": 108}\n',
    }
    for name, content in contents.items():
        (folder / name).write_bytes(content)
    return {f"{REPO_DATA_PATH}/{name}": c for name, c in contents.items()}


def test_git_blob_sha_matches_git_hash_object():
    # `printf 'hello\n' | git hash-object --stdin`
    assert git_blob_sha(b"hello\n") == "ce013625030ba8dba906f756967f9e9ca394464a"


def test_live_files_match_what_the_exports_write():
    assert LIVE_FILES == (
        "latest_series.csv",
        "latest_meta.json",
        "pipeline_health.json",
    )


def test_nothing_is_committed_when_github_already_has_the_files(tmp_path):
    local = write_live_files(tmp_path)
    github = FakeGitHub({path: git_blob_sha(c) for path, c in local.items()})

    result = publish_dashboard_data(tmp_path, REPO, "test-token", session=github)

    assert result == {
        "published": False,
        "changed_files": [],
        "commit_sha": None,
        "branch_sha": "head-sha",
    }
    assert [method for method, _, _ in github.calls] == ["GET", "GET", "GET"]


def test_changed_files_are_published_as_one_fast_forward_commit(tmp_path):
    local = write_live_files(tmp_path)
    on_github = {path: git_blob_sha(c) for path, c in local.items()}
    series_path = f"{REPO_DATA_PATH}/latest_series.csv"
    on_github[series_path] = "older-sha"
    github = FakeGitHub(on_github)

    result = publish_dashboard_data(tmp_path, REPO, "test-token", session=github)

    assert result["published"] is True
    assert result["changed_files"] == ["latest_series.csv"]
    assert result["commit_sha"] == "new-commit-sha"

    writes = [(m, p, kw) for m, p, kw in github.calls if m != "GET"]
    assert [(m, p) for m, p, _ in writes] == [
        ("POST", "/git/blobs"),
        ("POST", "/git/trees"),
        ("POST", "/git/commits"),
        ("PATCH", "/git/refs/heads/main"),
    ]
    blob = writes[0][2]["json"]
    assert base64.b64decode(blob["content"]) == local[series_path]
    tree = writes[1][2]["json"]
    assert tree["base_tree"] == "base-tree-sha"
    assert [entry["path"] for entry in tree["tree"]] == [series_path]
    commit = writes[2][2]["json"]
    assert commit["parents"] == ["head-sha"]
    assert commit["tree"] == "new-tree-sha"
    assert commit["message"] == (
        "Refresh dashboard data (exported 2026-12-09 12:22 UTC)"
    )
    assert writes[3][2]["json"] == {"sha": "new-commit-sha", "force": False}


def test_the_token_is_sent_only_in_the_authorization_header(tmp_path):
    write_live_files(tmp_path)
    seen = []

    class Recorder(FakeGitHub):
        def request(self, method, url, headers=None, timeout=None, **kwargs):
            seen.append((url, headers, kwargs))
            return super().request(method, url, headers, timeout, **kwargs)

    publish_dashboard_data(tmp_path, REPO, "secret-token", session=Recorder({}))

    for url, headers, kwargs in seen:
        assert headers["Authorization"] == "Bearer secret-token"
        assert "secret-token" not in url
        assert "secret-token" not in json.dumps(kwargs)


def test_missing_token_fails_clearly(tmp_path):
    write_live_files(tmp_path)
    with pytest.raises(ValueError, match="DIFFICULT_RUN_GITHUB_TOKEN"):
        publish_dashboard_data(tmp_path, REPO, None, session=FakeGitHub({}))


def test_missing_live_file_fails_before_contacting_github(tmp_path):
    write_live_files(tmp_path)
    (tmp_path / "pipeline_health.json").unlink()
    github = FakeGitHub({})

    with pytest.raises(FileNotFoundError, match="pipeline_health.json"):
        publish_dashboard_data(tmp_path, REPO, "test-token", session=github)
    assert github.calls == []


def test_refused_token_explains_the_permission_it_needs(tmp_path):
    write_live_files(tmp_path)
    github = FakeGitHub({}, {("GET", "/git/ref/heads/main"): 401})

    with pytest.raises(PermissionError, match="Contents: read and write"):
        publish_dashboard_data(tmp_path, REPO, "expired", session=github)


def test_branch_moved_during_publish_is_reported_for_retry(tmp_path):
    write_live_files(tmp_path)
    github = FakeGitHub({}, {("PATCH", "/git/refs/heads/main"): 422})

    with pytest.raises(RuntimeError, match="retry"):
        publish_dashboard_data(tmp_path, REPO, "test-token", session=github)
