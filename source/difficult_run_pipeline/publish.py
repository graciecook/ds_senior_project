"""Send the dashboard's refreshed live data to GitHub so the public site updates.

After the daily export, this commits the files in the dashboard's live-data
folder to the repository's main branch as a single commit, using GitHub's Git
Data API. That commit starts the "Publish dashboard" workflow, which rebuilds
the dashboard and deploys it to GitHub Pages.

It needs a fine-grained GitHub token limited to this repository with
Contents: read and write. It never needs a local Git checkout or the host's
GitHub login. Files that already match GitHub are skipped; if none changed,
no commit is made.
"""

import base64
import hashlib
import json
from pathlib import Path

import requests


GITHUB_API = "https://api.github.com"
# Where the live files live in the repository.
REPO_DATA_PATH = "observable_dashboard/src/data/live"
# Written by latest_conditions.py and pipeline_health.py.
LIVE_FILES = ("latest_series.csv", "latest_meta.json", "pipeline_health.json")


def git_blob_sha(content):
    """Git's id for file contents, to compare with GitHub without a download."""
    header = f"blob {len(content)}\0".encode()
    return hashlib.sha1(header + content).hexdigest()


def commit_message(data_dir):
    """Name the commit after the export it publishes, when that is known."""
    try:
        meta = json.loads((Path(data_dir) / "latest_meta.json").read_text())
        extracted = meta["extracted_at_utc"][:16].replace("T", " ")
        return f"Refresh dashboard data (exported {extracted} UTC)"
    except (OSError, KeyError, TypeError, ValueError):
        return "Refresh dashboard data"


def publish_dashboard_data(data_dir, repo, token, branch="main", session=None):
    """Commit changed live-data files to ``branch`` of ``repo`` on GitHub.

    Returns whether a commit was made, which files changed and the new
    commit's id. Raises if the token is missing or refused, or if a live file
    is missing, so Airflow marks the task failed and retries it.
    """
    if not token:
        raise ValueError("DIFFICULT_RUN_GITHUB_TOKEN is not configured")
    if not repo:
        raise ValueError("DIFFICULT_RUN_GITHUB_REPO is not configured")

    data_dir = Path(data_dir)
    files = {}
    for name in LIVE_FILES:
        path = data_dir / name
        if not path.is_file():
            raise FileNotFoundError(
                f"{path} is missing; the dashboard export must run first"
            )
        files[f"{REPO_DATA_PATH}/{name}"] = path.read_bytes()

    http = session or requests.Session()
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    base_url = f"{GITHUB_API}/repos/{repo}"

    def call(method, path, **kwargs):
        response = http.request(
            method, base_url + path, headers=headers, timeout=60, **kwargs
        )
        if response.status_code in (401, 403, 404):
            raise PermissionError(
                f"GitHub refused {method} {path} ({response.status_code}). "
                "Check that DIFFICULT_RUN_GITHUB_TOKEN is valid, has not "
                f"expired, and has Contents: read and write on {repo}."
            )
        if response.status_code == 422 and path.startswith("/git/refs/"):
            raise RuntimeError(
                f"{branch} changed on GitHub while publishing; "
                "a retry will start from the new commit."
            )
        response.raise_for_status()
        return response.json()

    head_sha = call("GET", f"/git/ref/heads/{branch}")["object"]["sha"]
    base_tree = call("GET", f"/git/commits/{head_sha}")["tree"]["sha"]

    # What GitHub has in the live-data folder now, by path.
    listing = call("GET", f"/contents/{REPO_DATA_PATH}", params={"ref": head_sha})
    on_github = {item["path"]: item["sha"] for item in listing}

    changed = [
        path
        for path, content in files.items()
        if on_github.get(path) != git_blob_sha(content)
    ]
    if not changed:
        return {
            "published": False,
            "changed_files": [],
            "commit_sha": None,
            "branch_sha": head_sha,
        }

    tree = []
    for path in changed:
        blob = call(
            "POST",
            "/git/blobs",
            json={
                "content": base64.b64encode(files[path]).decode("ascii"),
                "encoding": "base64",
            },
        )
        tree.append(
            {"path": path, "mode": "100644", "type": "blob", "sha": blob["sha"]}
        )

    new_tree = call("POST", "/git/trees", json={"base_tree": base_tree, "tree": tree})
    commit = call(
        "POST",
        "/git/commits",
        json={
            "message": commit_message(data_dir),
            "tree": new_tree["sha"],
            "parents": [head_sha],
        },
    )
    # Fast-forward only: never overwrite commits pushed since the branch was read.
    call(
        "PATCH",
        f"/git/refs/heads/{branch}",
        json={"sha": commit["sha"], "force": False},
    )

    return {
        "published": True,
        "changed_files": [path.rsplit("/", 1)[-1] for path in changed],
        "commit_sha": commit["sha"],
        "branch_sha": commit["sha"],
    }
