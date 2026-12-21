"""InfoManager Highwind bot.

A normal Discord bot (its own bot account, not yours), invited to a server where the Highwind TOD
Bot is used: the HorizonXI Highwind Discord (an admin invites it) or your own server with the TOD
Bot added. It only reads the channel you pick and never posts. Bots can't run another bot's /tod,
so it picks up the TOD Bot's replies whenever someone runs /tod there (the full list), and its
"TOD Recorded" replies when someone reports a kill. The newest time per airship is kept in
/data/highwind.json and written to /data/highwind.txt, which the InfoManager relay
(im_friends.php, what=highwind) hands to the addon.

Settings (environment):
  DISCORD_TOKEN        the bot's token (Discord Developer Portal > your app > Bot)
  HIGHWIND_CHANNEL_ID  the channel's id (right-click #highwind-todos > Copy Channel ID); if left
                       empty, any channel named "highwind-todos" is used
  DATA_DIR             where highwind.txt goes (default /data)
"""
import json
import os
import time
import re
import tempfile

import discord

TOKEN = os.environ.get("DISCORD_TOKEN", "").strip()
CHANNEL_ID = os.environ.get("HIGHWIND_CHANNEL_ID", "").strip()
DATA_DIR = os.environ.get("DATA_DIR", "/data")
OUT = os.path.join(DATA_DIR, "highwind.txt")
STATE = os.path.join(DATA_DIR, "highwind.json")
SHIPS = ("bastok", "kazham", "san d", "windurst")
NAMES = ("Bastok", "Kazham", "San d'Oria", "Windurst")

intents = discord.Intents.default()
intents.message_content = True  # privileged: turn on "Message Content Intent" for the bot
client = discord.Client(intents=intents)


def wanted_channel(ch) -> bool:
    if CHANNEL_ID:
        return str(ch.id) == CHANNEL_ID
    return getattr(ch, "name", "") == "highwind-todos"


def message_text(msg: discord.Message) -> str:
    parts = [msg.content or ""]
    for e in msg.embeds:
        if e.title:
            parts.append(e.title)
        if e.description:
            parts.append(e.description)
        for f in e.fields:
            parts.append(f"## {f.name}\n{f.value}")
    return "\n".join(p for p in parts if p)


def is_tod_list(text: str) -> bool:
    low = text.lower()
    ships = sum(1 for s in SHIPS if s in low)
    return ships >= 2 and "last" in low


def ship_name(text: str):
    low = text.lower()
    for key, name in zip(SHIPS, NAMES):
        if key in low:
            return name
    return None


def load_state() -> dict:
    try:
        with open(STATE, encoding="utf-8") as f:
            data = json.load(f)
        return {k: int(v) for k, v in data.items() if k in NAMES}
    except (OSError, ValueError):
        return {}


def write_state(state: dict) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    for path, body in ((STATE, json.dumps(state)),
                       (OUT, "\n".join(f"## {n}\n**Last**: <t:{state[n]}:t>" for n in NAMES if n in state) + "\n")):
        fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(body)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)


def times_from(msg: discord.Message) -> dict:
    """Airship -> unix time from a TOD Bot message (the /tod list or a "TOD Recorded" embed)."""
    found = {}
    text = message_text(msg)
    if is_tod_list(text):
        # "## Bastok\n> **Last**: <t:1797716743:t> ..." (one block per airship)
        for block in re.split(r"##\s*", text)[1:]:
            name = ship_name(block.split("\n", 1)[0])
            m = re.search(r"last\W*<t:(\d+)", block, re.I)
            if name and m:
                found[name] = int(m.group(1))
    for e in msg.embeds:
        if (e.title or "").lower().startswith("tod recorded"):
            ship, when = None, None
            for f in e.fields:
                if f.name.lower() == "airship":
                    ship = ship_name(f.value)
                m = re.search(r"<t:(\d+)", f.value or "")
                if f.name.lower() == "time" and m:
                    when = int(m.group(1))
            if ship and when:
                found[ship] = when
    return found


def update(found: dict) -> None:
    if not found:
        return
    state = load_state()
    changed = False
    now = int(time.time())
    # A time in the future (a stale bad one) never blocks a real report.
    for name in [n for n, t in state.items() if t > now + 60]:
        del state[name]
        changed = True
    for name, t in found.items():
        # Reported with AM / PM swapped: up to 12 hours in the future. Take 12 hours off.
        if now + 60 < t <= now + 60 + 43200:
            t -= 43200
        if t > now + 60:
            continue
        if t > state.get(name, 0):
            state[name] = t
            changed = True
    if changed:
        write_state(state)
        print("saved Highwind times: " + ", ".join(f"{n} {t}" for n, t in sorted(found.items())), flush=True)


async def check(msg: discord.Message) -> None:
    # TOD Bot posts, and also a /tod reply that a person pasted (Discord's "Copy Text" keeps the
    # <t:...> times), so anyone in the channel can update everyone by pasting one.
    if msg.author == client.user or not wanted_channel(msg.channel):
        return
    update(times_from(msg))


@client.event
async def on_ready():
    print(f"logged in as {client.user}", flush=True)
    # Pick up the latest list that was posted while the bot was offline.
    watching = 0
    for guild in client.guilds:
        for ch in guild.text_channels:
            if not wanted_channel(ch):
                continue
            watching += 1
            print(f"watching #{ch.name} in {guild.name}", flush=True)
            try:
                async for msg in ch.history(limit=100):
                    if msg.author != client.user:
                        update(times_from(msg))
            except discord.Forbidden:
                print(f"no permission to read #{ch.name} history", flush=True)
    if not watching:
        print("no channel to watch: check HIGHWIND_CHANNEL_ID (or name a channel highwind-todos) "
              "and that the bot can see it", flush=True)
    elif not load_state():
        print("no Highwind times found yet: run /tod in the channel, or paste a /tod reply there", flush=True)


@client.event
async def on_message(msg):
    await check(msg)


@client.event
async def on_message_edit(_before, after):
    await check(after)


if __name__ == "__main__":
    if not TOKEN:
        raise SystemExit("Set DISCORD_TOKEN (see the README).")
    client.run(TOKEN)
