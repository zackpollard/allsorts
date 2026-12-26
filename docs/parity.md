# Compared with the official app

What the official Jellyfin app can do, and what Everyfin does on a TV and on a phone or tablet. "Yes" means built and tested here. How it has to behave stands in [requirements.md](requirements.md). A new client copies this table and fills in its own column.

The column for phones is that of Android, tried on emulated ones. An iPhone and an iPad have the same pages, tried on simulated ones. What is different there is said at the end.

## Watching

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Direct play, repackaging and conversion, chosen by what the device says it can play | Yes | Yes, asked of the phone itself |
| HDR10, HDR10+, HLG, and Dolby Vision as HDR or converted | Yes | Yes, where its screen shows it. Nobody has seen it on a real phone yet |
| Resume, start over, next episode, "still watching?" | Yes | Yes |
| The list of what is lined up, for episodes and playlists: going to one, moving, taking out | Yes | Yes, pulled with a finger |
| Skipping intros, recaps, credits, previews and commercials | Yes | Yes |
| Chapters and preview pictures while scrubbing | Yes | Yes |
| Choice of version, audio, subtitles, quality, speed and picture size | Yes | Yes, with a quality of its own for mobile data |
| Further languages for when the wished one is missing | Yes, the official app has one language only | Yes |
| Watching without the server noting it | Yes, the official app has nothing like it | Yes |
| Text subtitles with their own look, timing and a second language | Yes | Yes |
| Subtitles made of pictures | Those of Blu-ray discs yes. Those of DVDs and broadcasts are drawn in by the server | The same |
| Finding and deleting subtitles | Yes | Yes |
| Intros before a film, films in several files, extras, trailers on the server | Yes | Yes |
| Trailers on YouTube | Yes, in the YouTube app of the TV | Yes, in the YouTube app or the browser |
| Theme songs and theme videos | Yes | Yes |
| Fonts, layout and movement of ASS subtitles | Yes, or in the look someone chose for all subtitles | The same |

## Live TV

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Guide, programmes, channels, recordings, schedule, series rules | Yes | Yes |
| Recording once or a whole series, with all options | Yes | Yes |
| Options of a recording while it runs | No, the server ignores them | No, the server ignores them |
| Pausing and rewinding a channel, going to live | Yes | Yes, by pulling the line |
| Typing a channel number | Yes | Yes, on large keys |
| Watching a running recording from its beginning, scrubbing, going to live | Yes | Yes |
| Last channel, channel list over the picture | Yes | Yes, with what is on elsewhere below the picture |

## Libraries

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Films, series, collections, playlists, music videos, mixed libraries, folders | Yes | Yes |
| Sorting, filters, letters, picture shapes, first tab of each library | Yes | Yes, with letters to slide along |
| Home screen with the rows someone chose | Yes, also one with a collection, playlist or genre | Yes |
| Suggestions, upcoming, genres, studios, people, favourites, search | Yes | Yes |
| Making and changing playlists and collections | Yes, except renaming a collection | The same. A collection is renamed in the browser |
| Selecting several titles at once | No, awkward with a remote | Yes, with a word to undo it, which the official app has not |
| 4K and the kind of HDR on the page of a title | Yes | Yes |
| Media information, refreshing, deleting, splitting versions | Yes | Yes, also joining files as versions of one title |
| Editing metadata and pictures, identifying | No, administration | In the browser, with a way there from the menu of a title |
| Downloading, sharing | No, of no use on a TV | Downloads: yes. Sharing: no, the official app for Android has it neither |

## Beyond the library

The official app has none of this. It needs Seerr beside the server.

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Finding and requesting films and series that the library does not have | Yes | Yes |
| Choosing seasons, taking a request back | Yes | Yes |
| Discover, with the rows set up in Seerr | Yes | Yes |
| Approving and declining requests | Yes | Yes |
| All requests in a list, with what became of them | Yes | Yes |
| Reporting problems, choosing server and quality | No, in the browser | No, in the browser |

## Music

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Albums, artists, songs, genres, playlists, suggestions | Yes | Yes |
| Queue, repeat, shuffle, instant mix, lyrics, equal loudness | Yes | Yes, the queue pulled with a finger |
| Music that goes on while someone looks around | Yes | Yes, also with the screen off, with the controls of the system |
| Gapless playing and crossfade | No, neither does the official app on TVs | On an iPhone or iPad within an album. Else no |

## Photos and books

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Photos, albums, home videos, slideshow, zoom | Yes | Yes, with two fingers |
| EPUB books, CBZ comics, audiobooks | Yes | Yes |
| PDF books, CBR and CB7 comics | No, they need another library | No, they need another library. The official app shows PDF in its web page |
| Links inside books | No, there is no pointer | No |

## People and devices

| Feature | TV | Phone and tablet |
| --- | --- | --- |
| Several people and servers, switching between them, a PIN for whoever wants one | Yes | Yes, in two taps |
| One server with an address at home and one outside, chosen by itself | Yes | Yes |
| Quick Connect, password, forgotten password | Yes | Yes, and signing in a TV with the camera or its six digits |
| Letting in several people at once, with one QR code | Yes, with this app on a phone | Yes, this is where it is done |
| Being controlled from a phone, controlling another device | Yes | Yes, with the lock screen and the keys at its side |
| Watching together | Yes | Yes |
| Messages from the server | Yes | Yes |
| Profile, password, playback, subtitle, home and display settings | Yes | Yes, with a search in them |
| Texts and pictures in a larger size | Yes | Yes, as large as the phone wants its texts, or by a level of its own |
| Adding a profile picture | No, a TV has no files to pick | Yes, with the part of it that everybody sees |
| Screensaver | Yes | No, a phone darkens its screen by itself |
| Server administration | No, that stays in the web dashboard | In the browser, with a way there from the settings |
| Languages other than English | Not yet | Not yet |
| Colour themes, own styles | No | No. There are icons to choose from |

## Only on a phone or a tablet

| Feature | Official app for Android | Everyfin |
| --- | --- | --- |
| Music while the app is out of sight, on the lock screen, with headphones and a watch | Yes | Yes |
| A video in a small window, by itself when one leaves | Yes | Yes |
| Fingers on a video: back and on, brightness, loudness, faster while held, larger with two | Yes | Yes |
| A lock against fingers, turning the video by a button | Yes | Yes |
| Android Auto | Music, books and playlists, with a player that knows nothing of the one in the app | The same player and queue as in the app |
| The app itself on the screen of a car | No | Yes, a picture only while it is parked |
| Chromecast | Only in the version from Google Play | Yes, without any of Google's code |
| What another device plays, on the lock screen | Yes | Yes |
| Downloads, and the app without its server | Films and episodes play in the app, all else in others. What was watched is not told | Yes: everything plays in the app, also in the car, and what was watched is told without opening it |
| Pages about a title elsewhere, such as IMDb | Yes | Yes |

What the official app has on a phone and Everyfin leaves out:

| Feature | Why |
| --- | --- |
| The sound of a video going on with the screen off | A video pauses when it is out of sight, unless it is in the small window. It would be a switch, and nobody has asked for it |
| Playing in another app, such as VLC | How far one is and the chosen tracks get lost there. What a phone cannot play by itself, the server converts |
| Copying the address of a video | Whoever has that address has the sign-in of the person as well |
| Choosing the player, the decoder, the way to the screen and how much is loaded ahead | The app finds out what works, and tries the next way by itself |
| Keeping the brightness of the last video | Each video begins as bright as the phone is |
| Links to a title for others | The official app has them in a browser only |
| Renaming files, changing pictures and texts of titles | One tap leads to the page of the server for that |

What is different on an iPhone and an iPad: the small window shows a video without its subtitles, how loud it is only its keys change, and an iPad does not turn a video by a button. Files that play as they are go on coming while the app is asleep, and copies that the server makes only while it is open. A server hears what was watched without it when iOS lets the app do so, or when somebody opens it. Their controls do not show what plays on another device, and a code read by the camera of the phone itself leads to the page of the server, not into the app. Android Auto has no counterpart there. The small window, the camera and downloads were not tried on a real one yet.
