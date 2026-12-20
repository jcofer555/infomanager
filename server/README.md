# InfoManager relay (friend locations + Highwind times)

One small web page (`im_friends.php`) that InfoManager talks to:

- **Friend locations:** everyone who uses the same server address and group key sees each other's zone and map square (like J-5) in the Friends tab. It keeps only character name, zone, square and time, and forgets anything older than 15 minutes.
- **Highwind times (optional):** a Discord bot reads the Highwind TOD Bot's replies in #highwind-todos and the addon imports them on the Resets tab.

Everything here runs in Docker: `php:8.3-apache` for the page, `cloudflare/cloudflared` for the tunnel, and a tiny Python bot for Highwind.

## 1. Put it on your server (Unraid)

1. Copy this whole `server` folder to `/mnt/user/appdata/infomanager-relay` (from the addon folder on your PC: `addons\infomanager\server`).
2. In that folder, copy `.env.example` to `.env`.
3. In Unraid, install **Docker Compose Manager** from Apps. Under Docker > Compose, click **Add New Stack**, name it `infomanager-relay`, and point it at `/mnt/user/appdata/infomanager-relay` (or paste in `docker-compose.yml` and the `.env` values).

Any other machine with Docker works the same: `docker compose up -d` in the folder.

## 2. Make it reachable for your friends (Cloudflare Tunnel)

**With a domain on Cloudflare (stable address, recommended):**

1. Sign in at dash.cloudflare.com (free). Your domain must use Cloudflare (about $10 a year if you don't have one; you can buy it there).
2. Zero Trust > Networks > Tunnels > **Create a tunnel** > Cloudflared. Name it `infomanager`.
3. It shows a `docker run ... --token eyJ...` command. Copy just the token into `TUNNEL_TOKEN=` in `.env`.
4. Add a **Public hostname**: subdomain e.g. `im`, your domain, Service type `HTTP`, URL `relay:80`.
5. Start (or restart) the stack. Your server address for the addon is `https://im.yourdomain.com/im_friends.php`.

**No domain (quick tunnel, for trying it out):** start it with
`docker compose -f docker-compose.yml -f docker-compose.quick-tunnel.yml up -d`, then find the `https://....trycloudflare.com` address in the tunnel container's log. Add `/im_friends.php` to it. This address changes every time the container restarts.

**Test it:** open `https://<your address>/im_friends.php?key=testtest1` in a browser. An empty page means it works; "bad key" means the key was too short.

## 3. In the game

Friends tab > **Share locations with friends**: tick sharing, enter the server address and a group key you make up (8+ characters), and click **Start helper** (or tick **Start it with the addon**, or type `/friendshare`). Give the address and key only to the friends who should see you. If the server can't be reached, the Friends tab and chat say so.

## 4. Optional: Highwind times from Discord

This uses a real Discord bot account (not yours), so it is allowed by Discord's rules, but **a server admin of the HorizonXI Highwind Discord has to invite it** to #highwind-todos. Bots can't run the TOD Bot's `/tod` themselves; this one picks up the list every time anyone runs it (and the latest one when it starts).

1. discord.com/developers/applications > **New Application** (e.g. "InfoManager Highwind").
2. **Bot** tab: Reset Token and copy it into `DISCORD_TOKEN=` in `.env`. Turn on **Message Content Intent**.
3. **OAuth2 > URL Generator**: scope `bot`, permissions **View Channels** and **Read Message History**. Send the link to a Highwind Discord admin and ask them to add it (only #highwind-todos needs to be visible to it).
4. In Discord, right-click #highwind-todos > **Copy Channel ID** (turn on Developer Mode in Discord settings first) and put it in `HIGHWIND_CHANNEL_ID=`.
5. Start it: `docker compose --profile highwind up -d` (in Compose Manager, add `--profile highwind` to the stack's up options, or remove the `profiles:` line from the `highwind-bot` service).

The addon's helper asks the server for the latest list every minute and the Resets tab imports it.
