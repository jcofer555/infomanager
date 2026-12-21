# InfoManager relay (friend locations + Highwind times)

One small web page (`im_friends.php`) that InfoManager talks to:

- **Friend locations:** you and each friend who has the same location key on each other's Friends row see each other's zone and map square (like J-5) in the Friends tab. It keeps only character name, zone, square and time, and forgets anything older than 15 minutes.
- **Highwind times (optional):** a Discord bot reads the Highwind TOD Bot's replies in #highwind-todos and the addon imports them on the Resets tab.

Everything here runs as plain Unraid Docker containers from templates (no Docker Compose): `php:8.3-apache` for the page, `cloudflare/cloudflared` for the tunnel, and `python:3.12-slim` for the optional Highwind bot. No images need building.

## 1. Put it on your server (Unraid)

1. Copy this whole `server` folder to `/mnt/user/appdata/infomanager-relay` (from the addon folder on your PC: `addons\infomanager\server`). From Windows that's `\\TOWER\appdata\infomanager-relay` if the appdata share is exported.
2. Copy the three files in `unraid` (`my-infomanager-relay.xml`, `my-infomanager-tunnel.xml`, `my-infomanager-highwind-bot.xml`) to the Unraid flash drive at `/boot/config/plugins/dockerMan/templates-user/` (from Windows: `\\TOWER\flash\config\plugins\dockerMan\templates-user`).
3. Docker tab > **Add Container** > **Template**: pick **infomanager-relay** under User templates, check the port (8088) and click **Apply**.
4. Test it from your PC: `http://UNRAID-IP:8088/im_friends.php?key=testtest1` in a browser. An empty page means it works; "bad key" means the key was too short.

## 2. Make it reachable for your friends (Cloudflare Tunnel)

**With a domain on Cloudflare (stable address, recommended):**

1. Sign in at dash.cloudflare.com (free). Your domain must use Cloudflare (about $10 a year if you don't have one; you can buy it there).
2. Zero Trust > Networks > Tunnels > **Create a tunnel** > Cloudflared. Name it `infomanager`.
3. It shows a `docker run ... --token eyJ...` command. Copy just the token (the `eyJ...` part).
4. Docker tab > **Add Container** > Template **infomanager-tunnel**, paste the token into **Tunnel token**, **Apply**.
5. Back in Cloudflare, add a **Public hostname**: subdomain e.g. `im`, your domain, Service type `HTTP`, URL `UNRAID-IP:8088` (your Unraid server's LAN address, like `192.168.1.50:8088`).
6. Your server address for the addon is `https://im.yourdomain.com` (with or without `/im_friends.php` on the end; the addon adds it if it's missing). Test it in a browser with `/im_friends.php?key=testtest1` on the end, as above.

**No domain (quick tunnel, for trying it out):** add the **infomanager-tunnel** template, then switch on **Advanced View** and change **Post Arguments** to `tunnel --no-autoupdate --url http://UNRAID-IP:8088` (leave the token empty; untick Required if it complains). Its log shows a `https://....trycloudflare.com` address; that's your server address. This address changes every time the container restarts.

## 3. In the game

Friends tab > **Share locations with friends**: tick sharing, enter the server address and click **Start helper** (or tick **Start it with the addon**, or type `/friendshare`). Then give each friend their own location key: **Key** on their row > **Make one** > **Save and tell it to them**. Their InfoManager fills it in on your row for them (if you're on their friends list), or they paste it into **Key** on your row. You see each other only when both rows have the same key. If the server can't be reached, the Friends tab and chat say so.

## 4. Optional: Highwind times from Discord

This is a real Discord bot account (not your own account), so it is allowed by Discord's rules. It only reads one channel and never posts. **Bots can't run the TOD Bot's `/tod` themselves**, so this bot saves the times every time the Highwind TOD Bot posts in a channel it can see: a `/tod` list, or a "TOD Recorded" kill report. When it starts, it also reads the last 100 messages there.

### Make the bot (once)

1. discord.com/developers/applications > **New Application** (e.g. "InfoManager Highwind").
2. **Bot** tab: Reset Token and copy it (you paste it into the template in step 5). Turn on **Message Content Intent**.
3. **OAuth2 > URL Generator**: scope `bot`, permissions **View Channels** and **Read Message History**. Open the link it makes and add the bot to **your own Discord server**.
4. In your server, make a channel named `highwind-todos`. Right-click it > **Copy Channel ID** (turn on Developer Mode in Discord settings > Advanced first) and keep it for step 5.
5. Docker tab > **Add Container** > Template **infomanager-highwind-bot**: paste the token and the channel ID, keep **Data** the same folder as the relay's, **Apply**. Its log (Docker tab > the bot's icon > Logs) shows "saved Highwind times" when it picks some up. It installs discord.py each time it starts, so give it a few seconds.

### Getting the times into your channel

Pick whichever works. They can be combined.

- **Paste it yourself:** in Discord, right-click a Highwind TOD Bot `/tod` reply > **Copy Text**, and paste it into your `highwind-todos` channel. The bot reads pasted lists too, so one paste updates everyone using your server.

- **Follow the HorizonXI channel (best, if offered):** in the HorizonXI Highwind Discord, if #highwind-todos shows a **Follow** button, follow it into your `highwind-todos` channel. Every post there is copied to yours and the bot reads it, so everyone's kills come in automatically.
- **Add the Highwind TOD Bot to your server:** its data is shared across servers, so `/tod` in your channel shows the same community times. Ask the TOD Bot's maker (clanofartisans on GitHub) for an invite link if there isn't a public one. Then anyone (you or the bot's other users) running `/tod` there updates the server.
- **Ask a HorizonXI Highwind Discord admin** to add your bot (step 3's link) to #highwind-todos. Then use that channel's ID as the bot's **Channel ID** instead.

If none of these are possible, the Resets tab's clipboard import and clipboard helper still work without a server.

### Letting other addon users use it

**Highwind public** = `1` in the relay template (the default) lets anyone with your server address get the Highwind times, with no group key. Friend locations still need the group key. To share it, just give people your address (`https://im.yourdomain.com`). In game they go to **Resets > Highwind**, paste it into **Server address (automatic times)**, and click **Start server helper** (it starts with the addon after that). Times update every minute and the spawn alert works as usual. Set it to `0` to require the group key for Highwind too.

### Notes

- The tunnel container keeps restarting if its token is empty. Fill it in, or use the quick tunnel above.
- To update after an addon update, copy the `server` folder again and restart the containers.
- Everything the bot saves is in `data/highwind.json` and `data/highwind.txt`.
