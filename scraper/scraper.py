#!/usr/bin/env python3
"""
Security Monitor — GitHub Issue Scraper
========================================
Scans a list of GitHub repositories for security-related keywords in issues
and writes new findings to a Firestore "findings" collection.

Each finding document uses a deterministic ID derived from (repo, issue URL,
keyword) so the script is safe to run repeatedly — no duplicates are created.

Environment variables required:
  GH_PAT                        GitHub personal access token (read:repo scope)
  FIREBASE_SERVICE_ACCOUNT_PATH Path to Firebase service account JSON key file

Configuration files (in the same directory as this script):
  repos.txt     One entry per line — either "owner/repo" or a full GitHub URL
                like https://github.com/owner/repo. Lines starting with # are ignored.
  keywords.txt  One keyword per line. Optionally append ::<severity> to override
                the default severity (e.g. "backdoor::critical"). # lines ignored.
"""

import hashlib
import logging
import os
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import firebase_admin
from firebase_admin import credentials, firestore
from github import Github, GithubException, RateLimitExceededException

# ── Logging ─────────────────────────────────────────────────────────────────

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s  %(levelname)-7s  %(message)s",
    datefmt="%H:%M:%S",
)
log = logging.getLogger(__name__)

# ── Paths ────────────────────────────────────────────────────────────────────

SCRIPT_DIR = Path(__file__).parent


# ── Helpers ──────────────────────────────────────────────────────────────────

def load_lines(filename: str) -> list[str]:
    """Read a text file, stripping blanks and # comments."""
    path = SCRIPT_DIR / filename
    if not path.exists():
        log.error("Config file not found: %s", path)
        sys.exit(1)
    return [
        line.strip()
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    ]


def normalise_repo(entry: str) -> str:
    """
    Accept either  owner/repo  or any GitHub URL and return  owner/repo.
    Examples that all produce "torvalds/linux":
      torvalds/linux
      https://github.com/torvalds/linux
      https://github.com/torvalds/linux/issues
      http://github.com/torvalds/linux.git
    """
    entry = entry.strip().rstrip("/")
    # Already in owner/repo form (no slashes beyond the one separator)
    if re.fullmatch(r"[^/]+/[^/]+", entry):
        return entry
    # Extract from a GitHub URL
    match = re.search(r"github\.com/([^/]+/[^/]+?)(?:\.git|/.*)?$", entry)
    if match:
        return match.group(1)
    raise ValueError(f"Cannot parse repo entry: {entry!r}")


def parse_keywords(raw_lines: list[str]) -> list[tuple[str, str]]:
    """
    Parse keyword lines into (keyword, severity) pairs.
    Format: "keyword text"  →  severity auto-detected
            "keyword::high"  →  severity overridden to "high"
    """
    result = []
    for line in raw_lines:
        if "::" in line:
            kw, sev = line.split("::", 1)
            result.append((kw.strip(), sev.strip().lower()))
        else:
            result.append((line.strip(), _infer_severity(line.strip())))
    return result


# Default severity inference — keywords not matched here get "medium"
_SEVERITY_PATTERNS: list[tuple[str, str]] = [
    # Critical
    ("supply-chain attack",       "critical"),
    ("supply chain attack",       "critical"),
    ("supply chain compromise",   "critical"),
    ("backdoor",                  "critical"),
    ("malware",                   "critical"),
    ("remote code execution",     "critical"),
    ("arbitrary code execution",  "critical"),
    ("rce",                       "critical"),
    ("typosquatting",             "critical"),
    ("typosquat",                 "critical"),
    ("dependency confusion",      "critical"),
    ("package hijack",            "critical"),
    ("compromised package",       "critical"),
    # High
    ("zero-day",                  "high"),
    ("0day",                      "high"),
    ("exploit",                   "high"),
    ("vulnerability",             "high"),
    ("cve-",                      "high"),
    ("compromised",               "high"),
    ("unauthorized access",       "high"),
    ("privilege escalation",      "high"),
    # Medium
    ("credential",                "medium"),
    ("token leak",                "medium"),
    ("secret exposed",            "medium"),
    ("api key",                   "medium"),
    ("hardcoded password",        "medium"),
]


def _infer_severity(keyword: str) -> str:
    kw_lower = keyword.lower()
    for pattern, severity in _SEVERITY_PATTERNS:
        if pattern in kw_lower:
            return severity
    return "medium"


def extract_snippet(text: str, keyword: str, context: int = 150) -> str:
    """Return the text surrounding the first occurrence of keyword."""
    idx = text.lower().find(keyword.lower())
    if idx == -1:
        return ""
    start = max(0, idx - context // 2)
    end   = min(len(text), idx + len(keyword) + context // 2)
    chunk = text[start:end].replace("\n", " ").strip()
    if start > 0:
        chunk = "…" + chunk
    if end < len(text):
        chunk = chunk + "…"
    return chunk


def finding_doc_id(repo: str, issue_url: str, keyword: str) -> str:
    """
    Deterministic 24-char Firestore document ID.
    The same (repo, url, keyword) triple always produces the same ID,
    so running the scraper multiple times never creates duplicate documents.
    """
    raw = f"{repo}|{issue_url}|{keyword.lower()}"
    return hashlib.sha256(raw.encode()).hexdigest()[:24]


# ── Core scraping logic ───────────────────────────────────────────────────────

def scrape_repo(
    gh: Github,
    db,
    repo_name: str,
    keywords: list[tuple[str, str]],
    lookback_hours: int = 24,
) -> int:
    """
    Scan issues updated in the last `lookback_hours` hours for each keyword.
    Using 24 h (not just 4 h) gives a safety buffer so nothing is missed if
    a scheduled run is delayed or skipped.
    Returns the number of *new* findings written to Firestore.
    """
    new_count = 0
    try:
        repo = gh.get_repo(repo_name)
        since = datetime.now(timezone.utc) - timedelta(hours=lookback_hours)
        log.info("  Fetching issues updated since %s for %s …",
                 since.strftime("%Y-%m-%d %H:%M UTC"), repo_name)
        issues = repo.get_issues(state="all", since=since)

        for issue in issues:
            # GitHub API returns PRs via get_issues(); skip them
            if issue.pull_request:
                continue

            title = issue.title or ""
            body  = issue.body  or ""
            text  = f"{title}\n{body}"

            for keyword, severity in keywords:
                if keyword.lower() not in text.lower():
                    continue

                doc_id  = finding_doc_id(repo_name, issue.html_url, keyword)
                doc_ref = db.collection("findings").document(doc_id)

                # Skip findings we've already recorded
                if doc_ref.get().exists:
                    continue

                snippet = extract_snippet(text, keyword)

                doc_ref.set({
                    "repo":         repo_name,
                    "keyword":      keyword,
                    "url":          issue.html_url,
                    "date":         datetime.now(timezone.utc),
                    "severity":     severity,
                    "snippet":      snippet,
                    "issue_number": issue.number,
                    "issue_title":  title[:200],
                })

                log.info(
                    "    [%s] #%d — %s  →  \"%s\"",
                    severity.upper(), issue.number, title[:55], keyword,
                )
                new_count += 1

    except RateLimitExceededException:
        log.warning("  GitHub rate limit reached — skipping remaining issues in %s", repo_name)
    except GithubException as exc:
        log.error("  GitHub error for %s: %s %s", repo_name, exc.status, exc.data)

    return new_count


# ── Entry point ──────────────────────────────────────────────────────────────

def main() -> None:
    # ── Load config ──────────────────────────────────────────────────────────
    raw_repos = load_lines("repos.txt")
    repos = []
    for entry in raw_repos:
        try:
            repos.append(normalise_repo(entry))
        except ValueError as exc:
            log.warning("Skipping invalid repo entry — %s", exc)

    kw_lines = load_lines("keywords.txt")
    keywords = parse_keywords(kw_lines)

    log.info("Repos: %d | Keywords: %d", len(repos), len(keywords))
    log.info("Keywords loaded: %s", [kw for kw, _ in keywords])

    # ── GitHub client ─────────────────────────────────────────────────────────
    token = os.environ.get("GH_PAT")
    if not token:
        log.error("GH_PAT environment variable is not set.")
        sys.exit(1)
    gh = Github(token, per_page=100)

    rate = gh.get_rate_limit().core
    log.info("GitHub rate limit: %d / %d remaining", rate.remaining, rate.limit)

    # ── Firebase client ───────────────────────────────────────────────────────
    sa_path = os.environ.get("FIREBASE_SERVICE_ACCOUNT_PATH", "serviceAccount.json")
    if not Path(sa_path).exists():
        log.error("Firebase service account file not found: %s", sa_path)
        sys.exit(1)

    cred = credentials.Certificate(sa_path)
    firebase_admin.initialize_app(cred)
    db = firestore.client()
    log.info("Firebase initialised.")

    # ── Scrape ────────────────────────────────────────────────────────────────
    total_new = 0
    for repo_name in repos:
        log.info("\nScanning %s …", repo_name)
        count = scrape_repo(gh, db, repo_name, keywords)
        total_new += count
        log.info("  → %d new finding(s) written", count)

    log.info("\nFinished. Total new findings: %d", total_new)


if __name__ == "__main__":
    main()
