# InfoManager relay (friend locations)

One small web page (`im_friends.php`) that InfoManager talks to:

- **Friend locations:** you and each friend who has the same location key on each other's Friends row see each other's zone and map square (like J-5) in the Friends tab. It keeps only character name, zone, square and time, and forgets anything older than 15 minutes.

Everything here runs as plain Unraid Docker containers from templates (no Docker Compose): `php:8.3-apache` for the page, and `cloudflare/cloudflared` for the tunnel. No images need building.

## 1. Put it on your server (Unraid)

1. Copy this whole `server` folder to `/mnt/user/appdata/infomanager-relay` (from the addon folder on your PC: `addons\infomanager\server`). From Windows that's `\\TOWER\appdata\infomanager-relay` if the appdata share is exported.
2. Copy the two files in `unraid` (`my-infomanager-relay.xml`, `my-infomanager-tunnel.xml`) to the Unraid flash drive at `/boot/config/plugins/dockerMan/templates-user/` (from Windows: `\\TOWER\flash\config\plugins\dockerMan\templates-user`).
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

## Notes

- The tunnel container keeps restarting if its token is empty. Fill it in, or use the quick tunnel above.
- To update after an addon update, copy the `server` folder again and restart the containers.
