# What is on everyfin.org

`public` has the files as they are. `infra` puts them online. Nothing there comes from anybody else, sets a cookie or sends anything, and `_headers` has browsers see to that.

- `index.html`, at `/`: the start page. `page.js` turns the arrow keys into a remote, lights the room and puts the device of the visitor first. Without it everything can still be read. The page names no version, and its downloads always lead to the newest release.
- `404.html`: what stands at an address that does not exist.
- `in.html`, at `/in`: where the QR code of a TV leads. A phone with the app never sees it. Any other goes on to the page of its own server at once.
- `.well-known/assetlinks.json`: tells Android that the app may open that address by itself. It has the fingerprint of the key that every release is signed with.

`tool/test_site.sh` tries the pages. The QR codes of the app lead here (`doorstepAddress`), so versions that are out need the last two files for good. Android looks for `assetlinks.json` when the app is installed.

To see them as Cloudflare hands them out, copy `public` and `_headers` into one empty folder and run `npx wrangler dev --assets <folder>`. That needs no account, and leaves out only `404.html`.

## Pictures

- `img/screens` has pictures of the app itself, signed in to a small server with open films. Its channels, programmes and people are invented. `index.html` says at its end who made what is in them, so another picture may need another line there.
- `img/rooms` was made in Blender out of plain shapes and calculated surfaces, with nothing from any collection. By night the picture of the app on the screen is the only light in the room, so another picture of the TV or the phone needs a new room too. The files for Blender are not here, because they are of no use without those pictures in full size.
- Every picture is there as AVIF, with ten bits so that the dark does not fall into steps, and as WebP for browsers without that.
- Browsers keep pictures for a week and fonts for a year. So one that changes gets a new name.
- `icon.svg` comes from `tool/make_icons.py`.
- `fonts` has only the letters that the page needs, taken from Figtree and Atkinson Hyperlegible Next. A letter that is missing comes from another typeface.
