# What is on everyfin.org

Files as they are, for any host of pages that serves `in.html` at `/in` and answers for `.well-known` over https without leading elsewhere. Nothing here comes from anybody else, sets a cookie or sends anything.

- `in.html`: where the QR code of a TV leads. A phone with the app never sees it. Any other goes on to the page of its own server at once.
- `.well-known/assetlinks.json`: tells Android that the app may open that address by itself. It has the fingerprint of the key that every release is signed with.

`tool/test_site.sh` tries the page. The QR codes of the app only lead here once `isDoorstepThere` in `packages/core/lib/src/constants.dart` is true. That has to wait until the page answers. Android looks for `assetlinks.json` when the app is installed, so it has to be there before a version with that is out.
