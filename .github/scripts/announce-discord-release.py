#!/usr/bin/env python3
"""Post a published FineWine release to Discord as a role-pinged announcement.

Two transports are supported; the bot is preferred when configured:

  Bot (recommended) — needs both:
    DISCORD_BOT_TOKEN     bot token from the Developer Portal (Bot tab)
    DISCORD_CHANNEL_ID    channel to post in

  Webhook (fallback) — used when the bot pair is not set:
    DISCORD_WEBHOOK_URL   channel webhook URL

Message content (environment):

    DISCORD_ROLE_ID        role to greet and ping, e.g. 123456789012345678 (optional)
    ANNOUNCE_KIND          "release" or "nightly" (default: release)
    ANNOUNCE_VERSION       version string shown in the message
    ANNOUNCE_URL           release page URL (the downloads)
    ANNOUNCE_SUMMARY_PATH  the AI model's friendly summary (generate-release-notes.py's
                           AI_PATH output); empty or missing when the model was down,
                           and then the post leaves the summary part out
    ANNOUNCE_COMMITS       commit list, one "<short sha> <subject>" per line

The post is plain message text in this shape (see build_content):

    Hey @Role!

    There's a new <nightly/release> build! The latest version is: <VERSION> and
    contains the following fixes and improvements:

    <AI summary>

    And here is the more technical stuff:
    <commit list>

    You can find the latest downloadable(s) here: <URL>

Discord caps a message at 2000 characters: the commit list is cut first (with an
"…and N more" line), then the summary; the greeting and the link always stay.

With a bot, a message posted to an Announcement channel (type 5) is also
crossposted, so it notifies every channel following it. With a webhook that is
not possible (crossposting requires bot auth).

Role pings: a webhook can only ping a role that has "Allow anyone to @mention
this role" enabled. A bot with the "Mention @everyone, @here, and All Roles"
permission can ping non-mentionable roles. `allowed_mentions` only filters
mentions; it does not grant permission to make them.

A Discord failure must never turn a successful release red, so this script warns
and exits 0 once retries are exhausted.
"""

from __future__ import annotations

import json
import os
import sys
import time
import urllib.error
import urllib.request

ATTEMPTS = 3
BACKOFF_SECONDS = (5, 15, 30)
CONTENT_LIMIT = 1990  # Discord rejects content over 2000 characters
SUMMARY_SHARE = 1100  # room the summary keeps even when the commit list is long
DISCORD_API = "https://discord.com/api/v10"
ANNOUNCEMENT_CHANNEL_TYPE = 5


def env(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


def read_summary(path: str) -> str:
    if not path:
        return ""
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read().strip()
    except OSError as error:
        print(f"::warning::could not read {path}: {error}", file=sys.stderr)
        return ""


def truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[: max(limit - 1, 0)].rstrip() + "…"


def commit_lines(commits: str) -> list[str]:
    """"abc1234 subject" lines -> Discord bullets with the hash as code."""
    out = []
    for line in commits.splitlines():
        line = line.strip()
        if not line:
            continue
        sha, _, subject = line.partition(" ")
        out.append(f"- `{sha}` {subject.strip()}" if subject else f"- {line}")
    return out


def fit_commits(bullets: list[str], budget: int) -> str:
    """As many bullets as fit in budget, then "…and N more commits"."""
    if not bullets:
        return "- (no commits recorded)"
    kept: list[str] = []
    for index, bullet in enumerate(bullets):
        rest = len(bullets) - index - 1
        more = f"\n…and {rest} more commits (see the release page)" if rest else ""
        candidate = "\n".join(kept + [bullet])
        if len(candidate) + len(more) > budget:
            break
        kept.append(bullet)
    omitted = len(bullets) - len(kept)
    text = "\n".join(kept)
    if omitted:
        more = f"…and {omitted} more commits (see the release page)"
        text = f"{text}\n{more}" if text else more
    return text


def build_content() -> str:
    role_id = env("DISCORD_ROLE_ID")
    kind = (env("ANNOUNCE_KIND") or "release").lower()
    version = env("ANNOUNCE_VERSION") or "(unknown)"
    url = env("ANNOUNCE_URL")
    summary = read_summary(env("ANNOUNCE_SUMMARY_PATH"))
    bullets = commit_lines(os.environ.get("ANNOUNCE_COMMITS", ""))

    greeting = f"Hey <@&{role_id}>!" if role_id else "Hey everyone!"
    tail = f"\n\nYou can find the latest downloadable(s) here: {url}" if url else ""
    if not summary:
        # No AI text (model down or no API key): leave that part out entirely.
        head = (
            f"{greeting}\n\n"
            f"There's a new {kind} build! The latest version is: **{version}**\n\n"
            f"Here is what changed:\n"
        )
        room = CONTENT_LIMIT - len(head) - len(tail)
        return head + fit_commits(bullets, room) + tail

    head = (
        f"{greeting}\n\n"
        f"There's a new {kind} build! The latest version is: **{version}** and contains "
        f"the following fixes and improvements:\n\n"
    )
    middle = "\n\nAnd here is the more technical stuff:\n"

    room = CONTENT_LIMIT - len(head) - len(middle) - len(tail)
    # The summary gets what the commits leave over, but at least SUMMARY_SHARE.
    commits_full = "\n".join(bullets) or "- (no commits recorded)"
    summary_room = max(SUMMARY_SHARE, room - len(commits_full))
    summary = truncate(summary, min(summary_room, room - 80))
    commits = fit_commits(bullets, room - len(summary))
    return head + summary + middle + commits + tail


def build_payload() -> dict:
    role_id = env("DISCORD_ROLE_ID")
    return {
        "content": build_content(),
        # Explicit allowlist: ping only the announcement role, never @everyone/@here.
        "allowed_mentions": {"parse": [], "roles": [role_id]} if role_id else {"parse": []},
    }


def request_json(
    method: str,
    url: str,
    *,
    token: str = "",
    payload: dict | None = None,
    timeout: int = 30,
) -> dict:
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {
        "Content-Type": "application/json",
        "User-Agent": "EndfieldFineWine-ReleaseBot/1.0",
    }
    if token:
        headers["Authorization"] = f"Bot {token}"
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = response.read().decode("utf-8")
    return json.loads(body) if body else {}


def send_with_bot(*, token: str, channel_id: str, payload: dict) -> dict:
    # Channel type tells us whether the message can/should be crossposted.
    channel = request_json("GET", f"{DISCORD_API}/channels/{channel_id}", token=token)
    message = request_json(
        "POST",
        f"{DISCORD_API}/channels/{channel_id}/messages",
        token=token,
        payload=payload,
    )
    print(f"[discord] posted message {message.get('id', '<unknown>')}")

    if channel.get("type") == ANNOUNCEMENT_CHANNEL_TYPE and message.get("id"):
        try:
            request_json(
                "POST",
                f"{DISCORD_API}/channels/{channel_id}/messages/{message['id']}/crosspost",
                token=token,
                payload={},
            )
            print("[discord] crossposted to channels following this announcement channel")
        except Exception as error:  # noqa: BLE001 — crosspost is best-effort
            print(
                f"::warning::message posted but crosspost failed "
                f"(Manage Messages / Send Messages permission?): {error}",
                file=sys.stderr,
            )
    return message


def send_with_webhook(*, webhook_url: str, payload: dict) -> dict:
    message = request_json(
        "POST",
        webhook_url + "?wait=true",
        payload=payload,
    )
    print(f"[discord] posted message {message.get('id', '<unknown>')}")
    return message


# Channel permission bits the announcement needs (Discord "Permissions" docs).
PERMISSIONS = {
    "View Channel": 1 << 10,
    "Send Messages": 1 << 11,
    "Embed Links": 1 << 14,
    "Read Message History": 1 << 16,
    "Mention @everyone, @here, and All Roles": 1 << 17,
}
ADMINISTRATOR = 1 << 3


def missing_bot_permissions(*, token: str, channel_id: str, role_id: str) -> str:
    """Work out which channel permissions the bot lacks, for the failure message.

    Discord's 403 only says "Missing Permissions" (code 50013), not which one, so
    compute the bot's effective permissions in the channel the way Discord does:
    @everyone + its roles, then the channel's @everyone, role and member overwrites.
    """
    channel = request_json("GET", f"{DISCORD_API}/channels/{channel_id}", token=token)
    guild_id = channel.get("guild_id", "")
    me = request_json("GET", f"{DISCORD_API}/users/@me", token=token)
    member = request_json(
        "GET", f"{DISCORD_API}/guilds/{guild_id}/members/{me['id']}", token=token
    )
    roles = {
        r["id"]: r
        for r in request_json("GET", f"{DISCORD_API}/guilds/{guild_id}/roles", token=token)
    }
    member_roles = set(member.get("roles", []))

    perms = int(roles.get(guild_id, {}).get("permissions", "0"))
    for rid in member_roles:
        perms |= int(roles.get(rid, {}).get("permissions", "0"))
    if perms & ADMINISTRATOR:
        return ""

    overwrites = {o["id"]: o for o in channel.get("permission_overwrites", [])}
    everyone = overwrites.get(guild_id)
    if everyone:
        perms = (perms & ~int(everyone["deny"])) | int(everyone["allow"])
    allow = deny = 0
    for rid in member_roles:
        if rid in overwrites:
            allow |= int(overwrites[rid]["allow"])
            deny |= int(overwrites[rid]["deny"])
    perms = (perms & ~deny) | allow
    mine = overwrites.get(me["id"])
    if mine:
        perms = (perms & ~int(mine["deny"])) | int(mine["allow"])

    needed = dict(PERMISSIONS)
    mention_role = roles.get(role_id) if role_id else None
    if not mention_role or mention_role.get("mentionable"):
        needed.pop("Mention @everyone, @here, and All Roles")
    missing = [name for name, bit in needed.items() if not perms & bit]
    where = f"#{channel.get('name', channel_id)}"
    if not missing:
        return f"none found in {where} (check the server's AutoMod / onboarding rules)"
    return f"{', '.join(missing)} in {where} for bot {me.get('username', me['id'])}"


def report_failure(message: str) -> None:
    """Make a failed announcement visible on the run page, not only in the log."""
    print(f"::warning title=Discord announcement not posted::{message}", file=sys.stderr)
    summary = env("GITHUB_STEP_SUMMARY")
    if summary:
        try:
            with open(summary, "a", encoding="utf-8") as handle:
                handle.write(f"### ⚠️ Discord announcement not posted\n\n{message}\n")
        except OSError:
            pass


def describe(error: Exception) -> str:
    if isinstance(error, urllib.error.HTTPError):
        code = error.code
        hint = {
            400: "malformed payload (usually a bad role ID or channel ID)",
            401: "invalid bot token",
            403: "the bot cannot post here — grant View Channel, Send Messages, "
                 "Embed Links and (for non-mentionable roles) Mention Everyone",
            404: "unknown channel — check DISCORD_CHANNEL_ID and that the bot is "
                 "in the server",
            429: "rate limited",
        }.get(code, "")
        try:
            detail = error.read().decode("utf-8", "replace")[:600]
        except Exception:  # noqa: BLE001
            detail = ""
        return f"HTTP {code}{f' ({hint})' if hint else ''}: {detail}".strip()
    return str(error)


def post(payload: dict) -> None:
    token = env("DISCORD_BOT_TOKEN")
    channel_id = env("DISCORD_CHANNEL_ID")
    webhook_url = env("DISCORD_WEBHOOK_URL")

    if token and channel_id:
        transport = "bot"
        def send() -> dict:
            return send_with_bot(token=token, channel_id=channel_id, payload=payload)
    elif webhook_url:
        transport = "webhook"
        def send() -> dict:
            return send_with_webhook(webhook_url=webhook_url, payload=payload)
    else:
        print("[discord] no bot token/channel or webhook configured — skipping")
        return

    print(f"[discord] transport: {transport}")

    last_error: Exception | None = None
    for attempt in range(1, ATTEMPTS + 1):
        try:
            send()
            return
        except urllib.error.HTTPError as error:
            last_error = error
            if error.code == 429:
                wait = BACKOFF_SECONDS[attempt - 1]
                try:
                    wait = float(json.loads(error.read().decode("utf-8"))
                                 .get("retry_after", wait))
                except Exception:  # noqa: BLE001
                    pass
                print(
                    f"::warning::discord rate limited, retrying in {wait}s",
                    file=sys.stderr,
                )
                time.sleep(min(wait, 60))
                continue
            if error.code < 500:
                break  # 4xx other than 429 will not succeed on retry
        except Exception as error:  # noqa: BLE001 — network failures vary
            last_error = error

        if attempt < ATTEMPTS:
            wait = BACKOFF_SECONDS[attempt - 1]
            print(
                f"::warning::discord post attempt {attempt}/{ATTEMPTS} failed, "
                f"retrying in {wait}s: {describe(last_error)}",
                file=sys.stderr,
            )
            time.sleep(wait)

    detail = describe(last_error) if last_error else "unknown error"
    if (
        transport == "bot"
        and isinstance(last_error, urllib.error.HTTPError)
        and last_error.code == 403
    ):
        try:
            missing = missing_bot_permissions(
                token=token, channel_id=channel_id, role_id=env("DISCORD_ROLE_ID")
            )
            if missing:
                detail += f" — missing permission(s): {missing}"
        except Exception as error:  # noqa: BLE001 — the diagnosis is best-effort
            detail += f" — could not work out which permission is missing: {describe(error)}"
    report_failure(f"not posted after {ATTEMPTS} attempts: {detail}")


def main() -> int:
    payload = build_payload()
    print(f"[discord] announcing: {payload['content']}")
    post(payload)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
