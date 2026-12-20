"""InfoManager Highwind bot.

A normal Discord bot (its own bot account, not yours). A server admin of the HorizonXI Highwind
Discord has to invite it to #highwind-todos. It only reads that channel: whenever the Highwind TOD
Bot posts its airship list (someone ran /tod), it saves the text to /data/highwind.txt, which the
InfoManager relay (im_friends.php, what=highwind) hands to the addon. It never posts anything.

Settings (environment):
  DISCORD_TOKEN        the bot's token (Discord Developer Portal > your app > Bot)
  HIGHWIND_CHANNEL_ID  the channel's id (right-click #highwind-todos > Copy Channel ID); if left
                       empty, any channel named "highwind-todos" is used
  DATA_DIR             where highwind.txt goes (default /data)
"""
import os
import re
import tempfile

import discord

TOKEN = os.environ.get("DISCORD_TOKEN", "").strip()
CHANNEL_ID = os.environ.get("HIGHWIND_CHANNEL_ID", "").strip()
DATA_DIR = os.environ.get("DATA_DIR", "/data")
OUT = os.path.join(DATA_DIR, "highwind.txt")
SHIPS = ("bastok", "kazham", "san d", "windurst")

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


def save(text: str, when) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    body = f"{text}\n(saved from Discord {when.isoformat()})\n"
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(body)
    os.chmod(tmp, 0o644)
    os.replace(tmp, OUT)
    print(f"saved Highwind times from {when.isoformat()}", flush=True)


async def check(msg: discord.Message) -> None:
    if not msg.author.bot or msg.author == client.user or not wanted_channel(msg.channel):
        return
    text = message_text(msg)
    if is_tod_list(text):
        save(text, msg.created_at)


@client.event
async def on_ready():
    print(f"logged in as {client.user}", flush=True)
    # Pick up the latest list that was posted while the bot was offline.
    for guild in client.guilds:
        for ch in guild.text_channels:
            if not wanted_channel(ch):
                continue
            try:
                async for msg in ch.history(limit=50):
                    if msg.author.bot and is_tod_list(message_text(msg)):
                        save(message_text(msg), msg.created_at)
                        break
            except discord.Forbidden:
                print(f"no permission to read #{ch.name} history", flush=True)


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
