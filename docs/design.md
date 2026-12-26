# Native Jellyfin client: design

Status: agreed, 22 December 2026. Phase 1 runs on the TV. First target: Samsung The Frame 2021 (QE50LS03AAUXU, Tizen 6.0).

## The idea

One app, written once in Flutter, compiled to native code for each platform. Video always goes through the platform's own hardware player. No web view anywhere.

Every client then has the same screens, the same behaviour and the same bug fixes, because it is the same code. Only a thin layer per platform differs: the video player, storage, and system integration.

## Why Flutter

Samsung allows two kinds of third-party TV app: web apps, and .NET packages (`.tpk`). Flutter apps ship as the second kind. The engine and tooling are maintained by Samsung, and Samsung's own Tizen 10 home screen is built with it.

| Option | Samsung TVs | Other platforms | Verdict |
| --- | --- | --- | --- |
| **Flutter** | 2021 and later | Most, from one codebase | **Chosen** |
| .NET with Samsung's NUI toolkit | 2018 and later | None: a separate UI per platform | Reaches older TVs, but every client is a rewrite |
| Shared Rust core, native UI per platform | Through .NET | All | Best fit per platform, but N user interfaces to build and debug |
| Web app | 2016 and later | All | What we are replacing |

The cost of this choice is Samsung TVs from 2020 and earlier. Flutter does not run on them: before Tizen 6.0, Samsung [loads no native library out of an app's folder](https://github.com/flutter-tizen/flutter-tizen/wiki/Limitations#tv-limitations) unless it has signed it, and Flutter is one. Two ways are left for them. A stick or box with Android can run this app, though none was tried yet. The official Jellyfin web app has to be installed from a file, because Samsung's shop [has taken nothing new for these TVs](https://github.com/jellyfin/jellyfin-tizen/issues/222#issuecomment-3566091979) since March 2025.

This app as a web page is not a third way. In the browser engine of a TV from 2020, on a PC and working as it would on the TV, it took 8 s to start and 0.1 s of work for each press. The TV would have to be as fast as that PC.

### Existing Flutter clients

Plezy and Fladder are open-source Flutter clients for Jellyfin, and both have unofficial Samsung ports. They show the approach works on Tizen 6.0. They also show the gaps: the Plezy port expects live TV to fail, limits video to 1080p H.264, and has not been tested beyond one TV. Forking one would be faster to start, but it brings a GPL-3.0 licence and a player design built around desktop and mobile. We start fresh and learn from their published test notes.

## Platform coverage

| Platform | Route | Confidence |
| --- | --- | --- |
| Samsung 2021 and later | `flutter-tizen`, maintained by Samsung | High |
| Android TV, Google TV, Fire OS, phones, tablets | Flutter | High |
| iPhone, iPad, Mac, Windows, Linux | Flutter | High |
| LG webOS 26 and later | LG's own `flutter-webos` SDK, released June 2026 | Good. LG updates its TVs of 2022 and later to webOS 26; older ones stay out. It has not run on a TV yet |
| Apple TV | `flutter-tvos`, a community project | Moderate; not backed by Google or Apple |
| Fire TV on Vega OS | React Native or web only | Needs its own UI |
| Roku | Roku's own language only (from memory, not re-checked) | Needs its own UI |

The last two can never share the UI code. They can share behaviour: `conformance/` holds the rules as data (given this media and this device, choose this playback method), and every client must pass the same cases.

## Shared core, separate quirks

Every platform shares the rules and the screens. Everything a platform does differently lives in its own folder, behind an interface:

| Each platform supplies | Example from the Frame |
| --- | --- |
| Video player | Samsung's public player, drawn into Flutter's window |
| Supported formats | MPEG-TS segments only, no DTS or TrueHD |
| Input | Which key means Back. Whether people are near, or across the room. Whether the system has a keyboard for text fields. What is at hand right now: fingers, a mouse, a keyboard |
| What the edges hold | Nothing. An iPhone has a notch and a bar at the bottom, and a window on an iPad has buttons in a corner |
| Full screen | None, it always fills the screen |
| Lifecycle | Sleep, wake, Art Mode |
| Whose it is | The room's, so whoever comes later has to say who they are. A phone is with whoever carries it |
| Storage and device details | Where settings are kept, model and system version |
| What texts call it | A TV. The start file says it, because the page for a failed start needs it as well |
| Media controls | None. Android, Linux, Windows and the Mac each have some |
| Network | None that ever changes. A phone says whether there is one, whether it costs something, and when it goes out another way |
| Clocks | How long the TV has been on, asleep or not. Its time of day is not to be relied on: owners of other Samsung TVs report 1970 or a random time without internet |

Shared code never asks which platform it is on. It reads what the platform supplied, such as "supports fMP4 segments: no". A quirk that cannot be described that way belongs inside the platform's folder.

Texts speak of the device they are on, and there are two ways for that in a language file. Most need only the word: `{device}` stands for "TV", "computer" or "device" in every text. Where the whole sentence is another one, as for what to press, `favorites_hint` has `favorites_hint_on_tv` and `favorites_hint_on_computer` beside it, the way plurals have `_one` and `_other`. A language whose grammar does not get by with one word uses the second way for any text. Both are settled when the file is read: 0.05 ms on a PC for all of them, and nothing afterwards.

Fully native apps per platform were considered. They would mean building each screen, and fixing each bug, once per platform. On the Frame every quirk found so far was in playback, which is already separate. Platforms that cannot run Flutter get their own app and must pass the shared `conformance/` cases.

### Typing at a desk

A TV gets our own keyboard on the screen, and a desk Flutter's own text field without anything of Material (`DeskText`). That one knows cursors, input methods and the clipboard of every system. What we add is where keys go, because every page listens for arrows and letters:

- Every key reaches the app first, and the input method only what the app has no use for. So while words are being chosen, the field lets all keys pass. Enter is never used up either. It comes back from the system as "done", unless the input method took it.
- Letters stop at the field, before a page takes them for a shortcut.
- An arrow that has nowhere to go in the text is not the field's any more, and does what it does everywhere: it leaves for whatever is next to it. The field offers it to what is around it by itself, because on a Mac Flutter would leave all arrows in a text to the system. The tests of typing run as Linux, Windows and a Mac.
- On Linux, Flutter tells GTK that a field is for a password, and input methods stay out of it. On Windows and a Mac nobody is told (read in Flutter's source). So there the app switches input methods on only where words are typed (`InputMethods`). Elsewhere they would on Windows also keep the letters and digits to themselves that are commands.

**Password managers.** How much they can do depends on the system, and the most works with Quick Connect in the browser, where they are at home.

| | What works |
| --- | --- |
| Linux | No way for a manager to find the fields of another program. Copying and pasting works, and so does a manager that types for you, such as KeePassXC: name, Tab, password, Enter. On Wayland the desktop has to allow that |
| Windows | The same. Flutter does not tell Windows what a field is for |
| Mac | The fields say that they are for a name and a password, which Flutter passes on. macOS can then offer what it has saved. Not tried yet |
| Android | The same as on a Mac. Not tried yet |
| iPhone, iPad | The same as on a Mac. Not tried yet. iOS only knows which password belongs to an app that is tied to a website, so whoever uses it will have to look for theirs |

### A mouse, and the keys of a computer

A list is one stop for the remote, and moves a highlight of its own (`RemoteArea`). The mouse moves the same one, so there is never a second.

- `Pressable` is around everything the mouse can press. Going over it moves the highlight and leaves the page where it is. A click is OK, and the other button is holding OK. What opens under a mouse at rest keeps its own highlight.
- There is one way back, `goBack()`. It sends the app what a TV sends for its Back key. Escape, the mouse and the arrow at the top left all use it, so no page has to know of them. Escape does so only at a desk: Flutter for Tizen gives that name to the Back key of the remote, and sends the message by itself once the key is let go (read in its source).
- A key first goes to what has focus. `ShortcutHost` gets only what nobody had a use for, so a letter that someone types is never a shortcut.
- Tab goes from one `RemoteArea` to the next, in the order they are read. One that has more than one stop in it says so with `onTab`. Flutter's own Tab knows only what has focus, and would take a whole list for one thing.
- `Markable` is around text that someone may want to copy, and never around what can be clicked. It is Flutter's `SelectableRegion` with a focus node that takes no focus, because that would take the keys from the page. So it looks for Ctrl+C by itself while something is marked.
- Up and down turn the volume of a video, as on YouTube, on Netflix and in Jellyfin's own page. In mpv they jump by a minute, and VLC wants Ctrl with them, but few know that. + and - are for wherever the arrows move a highlight. The digits that mpv takes are channel numbers here. So that one press is never for the controls and the next for the sound, the highlight goes to the controls of a video only with keys that mean them. The mouse takes focus along to a button there as everywhere, so `PlayerScreen` notes that, and gives focus back when an arrow is pressed or the mouse is on the picture again.
- A wheel can turn many small steps or a few large ones. `WheelSteps` makes whole ones of them, for how loud it is and for the pages of a book.
- The guide has a view and a highlight, and a hand moves each without the other. On a TV the view follows the highlight. How wide half an hour is at a desk comes from a name that has to fit in it, measured in the typeface in use, so nobody has to choose. A TV keeps its two and a half hours. With 300 channels on this Linux PC, busy with other work, 95 of 100 pictures were built in under 7 ms and drawn in under 12 ms, whether the mouse pointed, turned its wheel or dragged.
- Going over a page builds the two cards it is between and never a row or a page. The tests count that. On this Linux PC, busy with other work, 95 of 100 pictures were built in under 2 ms and drawn in under 9 ms, over the rows of the first page as well as over a library.

**Fingers, a mouse and keys** can all be there at once, and come and go. So nothing is decided by the kind of device, or once at the start. `Hands` goes by the last press, and `Hands.areFingers(context)` builds what depends on it anew, which is little: a highlight is only drawn while no finger is in use, and the area with the focus keeps its place all the same. That is why a key can show it again. Such a key does nothing else, because nobody can know what it would have pressed. A finger touches what it means, so it needs no highlight. That leaves out what a mouse has to have because it is over things before it presses them. On a tablet that is told apart at every press, and on a TV none of it exists: `Hands.of` is null there.

- **Two presses in one place** soon after each other are a double click, and the second is not for the page that has opened meanwhile. Until now any second press was swallowed. That was right for a mouse, which stays where it is, and wrong for thumbs, which are elsewhere already. Now both the time and the place count.
- **Small things** are pressed from the gap around them (`Reach`). Making them larger would have moved every page on every device, and Flutter only asks a thing about presses that are inside of what is around it. So `Reach` stands above all pages, knows all that is small, and moves a press that is on nothing to the closest of them, if that is really what lies there. It costs one more look for a press in a gap, and none for others.
- **Pulling down** (`PullToLoad`) belongs to what loads, and not to each page: `LoadView` has it, and so have the lists that load by themselves. The closest one around a list takes the pull, and the frames that only hold such lists have none.

**Full screen** is a small port, and null where the app always fills the screen. On Linux the runner asks the desktop for it, on the screen where the window is. The desktop can also do that itself, so the app goes by what the window says it is, and not by what it asked for.

**How large everything is** until someone chooses goes by the window (`TvCanvas.roomOn`). At one unit for each point, a page gets lost in a full window on a large screen. If it grew along with the window, a large screen would only show the same page larger. So 0.7 of the growth, as a power, goes into the size, and the rest is room for more. It is always one of the levels: while a window is pulled larger, the page then changes size a few times and not with every step, and the pictures on it are not fetched anew each time. With that the usual text is about 6 mm high, from its tallest to its lowest letters, on a 27-inch screen with 2560 by 1440 points and 5 mm on one with 3840 by 2160. A laptop with 1280 by 800 has 4 mm, from closer by. Apps get to know the points of a window and not the inches of the screen, so this is a guess that suits most, and the reason why there is a choice.

**The room a page has** is `Room`, and a page never asks for anything else, such as whether it is on a phone. `TvCanvas` measures it once, in units, so zoom levels, split screens and small windows all come out as the same few steps, and a page is only built again when the step changes. Margins, cards and gaps are in there. The sizes of texts are not: every text is given the one it has on a TV, and a `TextScaler` of ours (`RoomText`) makes the one of the step out of it. That way no text had to be touched, and none can be forgotten. Texts that the device wants larger go through it as well, once there is no room left to let everything grow. Whoever measures a text by hand has to ask it (`MediaQuery.textScalerOf`), and what has a fixed height for its lines multiplies that by `RoomText.growthOf`. On a TV both do nothing: `Room` is always the same there, and the canvas keeps its 1000 by 562.5 units at least. Elsewhere it goes down to 320 by 320, the narrowest that phones are.

**The lower edge.** Only what is at the top is taken away from a page as a whole. A list goes on to the foot of the screen and has `WithinEdges.lowerOf` below its last line, and `ListScroll.lower` keeps what is highlighted above that. Something of ours that lies there too does the same: `LowerEdge` puts the places and the strip with what plays in front of a page and adds their height to the `viewPadding` of what is behind them (`MoreEdges`). So no list knows about either, the heights are in one place, and they may come and go. Messages ask it as well, because they are not behind it. Beside a low page the arrow and the places have a column at the start, which is added at the side in the same way. The arrow has it only where the page keeps the 600 units of a middle one (`Room.hasColumn`), because pages with a list beside their title would have next to nothing left for that.

**One component, two forms.** A menu, a row of buttons and a page with a list are each the same component everywhere, and take another form by `Room` themselves, so none of the pages that use them knows about it. `showPanel` and every question push an `OverRoute`. Its `Panel` is at the side, or a `SheetPage` on a narrow page. The content sits under a `GlobalKey`, so that turning a phone does not start it over. A sheet has one finger to share between itself and the list in it. The list's `ScrollPhysics` asks the sheet first what it wants of each movement, and gets the rest: only that way both can change over in the middle of one. Flutter's `DraggableScrollableSheet` was left out, because it needs its height beforehand, and ours are as high as what is in them. `ButtonRow` is told what its buttons are for (`RowKind`) and which is the main one, and never how they lie. `SplitPage` hands what the list belongs to down to its `RowList` (`ListHead`), which begins with it: that makes one list to scroll, and still only builds the rows in sight. For the keys the two stay apart, because the head hangs its focus above the list and not in it.

**Pages about one thing.** On a TV every part of a `DetailsPage` has a fixed height, also when it is empty, so that nothing moves while the server answers. With less room that is a waste, and with large texts it is not enough. So there these parts are `Section.flowing`, as high as what is in them, and only the parts after them have heights that are known before they are built. The name must not move for that: it stands at the lower edge of a room of its own (`UnderSky`), and all that comes later goes below it. The episodes of a series on a phone are sections of the same column (`SeasonRows`), and not a list inside the page. Two things that scroll in the same direction share one finger badly, and the remote or a keyboard would have to go from one to the other. That leaves the question where to begin in a season of a hundred. A page that opens in its middle hides its own name, and one that begins with what was seen years ago is of no use, so `foldAround` leaves the earlier ones out until someone asks. Where the page began in a season is kept, or a marked episode would take away the line above it. The quick things of a page and its menu come from one list (`pageActions`): each button that a page shows knows the entry it stands for, so nothing is in both and nothing in neither. `ButtonRow` decides which of them are tiles. The sheet of a title (`TitleSheet`) is made of the same entries, those of `itemActions`, and has none of its own.

**A page that gets another form** keeps its place. An offset says nothing there, because everything above it has another height, or stands beside it. So `SectionColumn` notes which section was in sight, or has the highlight, and where. While the page is laid out in its new form, `PlacedScroll` puts it there, so no frame is drawn at the wrong place. The note stays until somebody moves the page: turned back, it is exactly where it was, however little fitted on the screen in between. The lines of a season are sections on a phone held upright and one row on its side. `RowPlace` says that they are the same. A list beside its picture (`SplitPage`) goes on from the line that was in sight in the same way. The cards of a collection are part of the page wherever there is a touchscreen, and a grid of their own only where there is none, because a finger that lands on such a grid never gets the page to its end.

**The places of the app** are one list in `HomeShell`, shown as the line of a TV or in a `PlacesBar`, which lies at the foot or down the side. The line has them all, and only the open one has a page: on a TV that is built again when someone comes back to it. The bar has five and keeps their pages, out of sight, without focus and with every animation at rest. What a page does from time to time goes through `WhileInFront`, which knows that. What it loads because something has changed goes through `KeptPage.whenShown`: at once on every page that is not kept, also under a video, and on one that is, once and only when somebody opens it. The content of a place sits under a `GlobalKey`, so that it stays as it is when a window changes from one form into the other. `LibrariesView` is the way to whatever has no room in the bar. A library opens from there as a page of its own (`PlaceScreen`), so there are never more than five to keep.

**Home has two forms.** Across the room, and at a desk with room for it, what is highlighted is described above the rows, and they scroll below that. A finger has no highlight. So wherever one may come, and on every narrow page, home is one list that begins with a `HomeHead`: what someone most likely goes on with (`Shelves.lead`). That is known as soon as the rows that would come first have answered, and its place is kept until then. It never follows a highlight, because its buttons act on what it names. Keys do not change that either: once they are in the rows, the head has gone up out of sight wherever those fill the page. Which form it is goes by what the device has (`atHand.touch`) and not by the hand that was used last: a tablet whose page turned into another one at the first key would lose its place each time.

**Another person** comes in through `openPersonMenu`, wherever their face is. It closes first, and does what was chosen after that with the page below it: that page goes with whoever it belongs to, and a sheet of ours that outlived it would show the next person what is not theirs. `enterPin` is a page or a panel, whichever it is called from, and nothing is loaded for somebody before it is right.

**Going back.** Every page is a `PageChange`. It decides each time whether it moves: only where people are near, a finger is at hand, and nobody has asked for less movement. Otherwise it is the same short fade as ever, so a TV draws not one layer more. The way is drawn straight by the animation, and the curve is on what drives it, because a finger that pulls sets that directly. `PullBack` lies around all pages, and is the one place that hears of fingers at the edge and of the four calls with which Android tells about its own gesture. A page that follows is a `PulledRoute`. It is let go of in one of two ways, back or whole again, and a page that has meanwhile gone or been covered ignores the finger. Who has a finger is settled by Flutter's gestures alone, never by whoever hears of it first: the edge asks before anything on the page, a line takes a finger as soon as it comes down (`FingerKept`), and the guide moves only once the finger is its own. A sheet is pulled by itself, because it shares the finger with its list. For what does not follow, `PullBack` sends the same message as the Back key when the finger is lifted, so `PopScope` stays the only place where a page says that it wants to be asked. We do not use Flutter's own signal for such a gesture (`didStartUserGesture`): it takes the focus from the page, and with it the keyboard and the highlight, also when the page comes back. On the first page of a phone nobody keeps Back, once home is at its top. Flutter tells Android so, and Android shows the home screen behind the app by itself.

**Small windows.** A page that is only of use as a whole, such as the digits of a PIN, is in a `WholeColumn`, which scales down what does not fit. The others scroll, or let a picture give way. Buttons over a video measure their names in the typeface and the size in use and leave out as many as it takes. `test/low_window_test.dart` opens what cannot scroll in the smallest window and at the largest zoom level. TVs have none of that: no page there is narrower than 1024 units, and a remote reaches what goes on beyond the edge.

**Samsung TVs** take a mouse on USB, and some have a remote that points. Flutter for Tizen passes on where it goes, all buttons and the wheel (read in its source, not tried on a TV). So a click opens a card there, the wheel scrolls, and moving it ends the screensaver, and it stays at that: `Hands` is null there, and the highlight belongs to the remote alone.

## Structure

```
apps/client/            the app: screens, components, one platform folder each
packages/jellyfin_api/  generated from the server's API description
packages/core/          all rules and state, pure Dart, no Flutter
packages/cast/          the line to Chromecasts, pure Dart, knows nothing of Jellyfin
conformance/            behaviour cases as JSON, shared with non-Flutter clients
tool/                   pinned toolchain, containers, test server, device scripts
```

Dependencies point one way: `client` uses `core`, and `core` knows only interfaces. `core` never touches the network, the disk or a player directly, so nearly every rule can be tested in milliseconds without a TV. A folder becomes its own package when a second app needs it.

Two versions of Flutter build it. The TV app needs `flutter-tizen`, which follows the official Flutter by weeks and leaves out some of its patches. Everything else takes the newest patch of the same 3.50 at once, because those mend hangs on Linux and crashes on Windows. `tool/env.sh` names both. They share one set of lock files, and `tool/check.sh` runs analysis and the client's tests with each. When to go to the next 3.x is up to the TV.

What goes on does so without a page. On a phone the page is the first thing to go, while the music plays on, and a car starts the app without ever showing one. So who is signed in, what plays and the line to the server belong to one object of the program (`Running`, with a `SessionKeeper` for each person), made before the first frame. Pages show what they find there and own nothing that has to outlive them: the first one opens on what plays. Whoever wants something from outside of a page, such as another device, headphones or the lock screen, comes in through one `Entrance` in `core`. Out of sight the same rule holds for all of it: music that may go on there starts at once, and a video waits until someone looks. Pictures that no page shows are let go of then, because the kept ones are a large part of what the app takes, and most of them are on the disk. The photos and the pages of a comic beside the one that is open are not, so those come from the server again as soon as someone is back.

**A device that is carried goes over to another network in the middle of a film.** The way out has a name (`Network.way`), and `Connection` keeps what it knows only for one address and one way together: a server with one address for everywhere looks the same from the street as from the sofa. On a change, `Playback` first only takes note (`changeLine`), because what comes in along the old line may do so for a while. From then on it takes one second without a picture to open the video again, instead of the 15 that a slow line gets. If the limit is known without trying out the line, it is compared at once, and the video only opened again when it changes something for this file (`adaptTo`).

**A quality that follows the line is judged by what comes in while a video plays** (`LineJudge`), because a test costs data and says nothing about the next minute. It looks once a second at how far the video has come in and how much waits to be shown. Less comes in time when what waits would be gone within 25 seconds; more only with room to spare, and never what has just been too much. Seconds in which nothing comes at all are left out: a tunnel is not a slow line. What it learns goes to `Connection`, so the next title begins with it.

The change itself is the harder half. The server makes each quality in a session of its own, in pieces that begin at the same places. So Media3 gets one list with all of them, written by the app, and `setBitrate` says which one to go on with (`QualityChoice.kt`): the pieces that are there play on, and no picture is lost. The server only learns of a quality when it is wanted, is asked for its first piece at once, and is told to stop the one before ten seconds later. The list of pieces of a two-hour film is 2 MB, which takes ten seconds on a line of 1.6 Mbit/s. All qualities have the same one but for the question in each address, so it is fetched once and the others are written from it (`WholeList`). Two things about Media3 that cost time to find: it goes back to the old quality when its decoders have read past the beginning of a piece, so one that is about to be shown must not be left; and on Android 16 the count of bytes that the system keeps for an app stands still for a second at a time, so the player counts its own, and for how long something was coming in. That gives the speed of a line that is mostly at rest, because the player is full. It does not for a file as it is, whose one connection stays open all the time, so what such a file shows is never taken for the most that a line carries. The file itself is no part of that list, because its pieces begin elsewhere: going over to it opens the player again, by the careful rules of all others.

**Other players are opened again**, and lose what was loaded. On a TV the picture was gone for 17 to 36 seconds with that. There were three reasons, and each has its answer:
- *It began too late.* The change was only begun with ten seconds left, and took longer. `LineJudge` now counts what the change takes (`ChangeCost`): the server until its first piece is made, which the last change has shown (5 seconds until there was one), the list of the pieces, and two pieces of the new quality on half of the line, because what plays takes the other half. It begins when no more waits than that. And where the TV cannot say how much waits, `SupplyGuess` counts on from the last time that it was known. That is no number to show, but good enough to be early. It counts with the most that the server may make of the film, and x264 stays far below that in quiet scenes. So it is only right for as long as the player is seen to rest between two pieces, which says that it is full. On a line that carries half as much again as the film needs, such a rest takes a second, and with a look a second each of them can be missed for minutes. That is why there are two looks a second once no rest was seen for six.
- *Everything came after the player was closed.* The first two pieces are now fetched by the app while the old quality still plays (`NextPieces`), and the player finds them on 127.0.0.1 (`PlaylistRelay.fetch`). They have to be the right ones: the picture has moved on by then, so the app begins with the piece that will be on when they are here, and leaves the ones before it out. Jellyfin goes on from where it is when up to eight are left out. It goes over when both are there and the picture has come to them, or as soon as the picture is about to stop, with whatever has come: the player gets the rest as it arrives. When the line has recovered by then, or the pieces do not come, everything is given back and nothing happens. `LineJudge` hears about that (`noteGivenUp`), because a quality that stayed was not too much for the line.
- *The TV's player loads the first piece of a list before it goes anywhere.* The server had to begin at the start of the film and then once more at the right place. `PieceSession` gives it a list that begins where the picture is. In that the player finds its way by itself, so a jump costs what it costs in the whole list. Only a jump to before that beginning opens the player again, with a list that begins there. It is also opened again when it ends up more than 15 seconds from where it was sent, and is not sent anywhere again after that. Players that begin where they are told to (`beginsAnywhere`) keep the whole list. A second try after a jump that got stuck fetches the list first, and begins at the right piece as well.

They still go up seldom and never only to try. A TV that rests between two pieces may have enough or wait for the server, so before it goes up the app asks the server how far it is. One that is done with a film says nothing more, just as any other does now and then, so silence is asked about twice. While the better quality gets ready the line can fall. It is given up as soon as less than 15 seconds wait to be shown: going over to it then would leave nothing at all on a line that carries even less than before.

Nobody has seen yet what the TV's player counts from when its list begins in the middle of a film. It may be the list, or the time that the pieces themselves say. `PieceSession` looks at the first thing it says once it plays, and takes both. It looks again after each jump. Near the beginning of a film both can be right then, so it changes over only when the other one fits better by more than the 5 seconds by which a player may miss a place.

**A player that is slow to close must not hold up anything but the next player.** The TV's player nearly always closes in less than a second. On 25 December 2026 it took 8 to 29 seconds five times in one evening, each time on a slow line or with the server gone. While it waits for a piece it does not let go. What is known of the rest, and what is done:
- A second player that was made beside one that still closed made the whole TV slow for as long as it was there: pictures took 2 to 13 seconds, and keys as long. That happened with all three that were made like that, and with none of the others. Why is not known. The TV has decoders for one or two. So the plugin waits for the end of the last one, up to 40 seconds, instead of 3 as before.
- A player used to be made on the thread that draws, with a dozen calls to the TV. That is done on its own thread now as well. Should a TV refuse that, it is made the old way, and the log says so.
- What the player still reads from the app is ended before it is closed (`PlaylistRelay.hangUp`), also when it never got ready.
- A jump has its time from when the player before is closed, also the first one of a film. That one closes a player when someone jumped before it was ready.
- One that never answers again is given up after those 40 seconds, whatever it was asked before.
- The server ends its conversion only once the player is closed, or after three seconds, and then once more at the real end. A player that finds the piece it waits for gone asks for the next one, and the server converted on from there for a minute, for nobody.
- `Playback.stop` waits three seconds at the most. Whoever leaves a film is on the page behind it at once in any case.

What a TV did meanwhile is in the log (`PlayerWatch`): after one second of a call, and then after two, four and so on, which other calls wait, what the player reads from the app, and how much memory is left. A build for development also says how long everything else took, and when the thread that draws or another one of the app stood still. Where both do, the TV had no time for the app.

The lists that the app writes are there on 127.0.0.1, where every other app on the device can ask for them too, and the addresses in them hold the token of whoever is signed in. So each has a long random name that only the player is told.

`packages/core/test/line_bench.dart` plays a film over lines that get slow or fast, have gaps, go through a tunnel or are shared by a crowd, in the time of a test. Run it by itself for a table of what someone would see of each, with `computer` for a player that has to be opened again, and `samsung` for one that behaves as that of a TV did on 25 December 2026. There a film of 6.5 Mbit/s on a line that falls to 3.5 was without a picture for 13.7 seconds before these three and is for 0.7 now, one of 26 on 10 for 16.6 and 1.7, one of two hours with 8 on 3.5 for 20.1 and 2.3. On forty crowded cells it is 5 seconds in ten minutes instead of 16, with a smaller picture. Judge by its ten crowded cells and not by one: which numbers look best for a single one is chance.

What the server makes was measured with Jellyfin 12.4 on films in 1080p. At 3, 6 and 8 Mbit/s it makes a picture of 1080 lines, for 1.4, 2.8 and 3.7 GB an hour, and at 1.5 and 4 Mbit/s one of 720, for 0.7 and 1.9. So a quality that follows the line passes over 4 Mbit/s.

The interface is built on Flutter's base widgets, not Material. Flutter 3.50 is moving Material out of the framework, and a TV interface should not look like an Android phone.

Two things about Flutter that cost time to find: whatever asks for its route is built again each time a page opens or closes over it, so that question stands in a small widget of its own beside the rows. And a row that starts beyond its end glides back while someone looks at it, so it starts at its end.

## Playback

This is where TV clients fail, so it gets the most structure.

1. **Know the device.** Nothing is listed per model. The app asks the device what it decodes and whether its screen shows HDR, each time it starts. A platform whose answer can change later gives a new one, and everything asks for it again where it is needed. See "What a Samsung TV says about itself".
2. **Ask the server.** The answers become a Jellyfin device profile. The server answers with direct play, remux or transcode.
3. **Play.** One state machine owns the player. Every command carries a generation number, so a late callback from the previous video can never affect the current one.
4. **Recover.** If direct play fails, step down to remux, then to transcode, keeping the position. The user sees one short message, not an error page.
5. **Report.** Start, progress, stop and transcode cleanup are part of the state machine, so they also happen on errors and when the TV suspends the app.

Opening the player takes two answers from the server: the title as it is now, and the way to play it. The page of a title asks for both as soon as someone has stayed on it for a moment, and so does a video for the next episode once that is offered. Whoever presses Play earlier has both asked at the same time, because the page knows enough about the title to guess the second question. Measured on a PC against a test server, from pressing Play to opening the player:

| The line adds to every answer | One question after the other, as before | Both at once | Asked beforehand |
| --- | --- | --- | --- |
| 0 ms | 32 ms | 19 ms | 3 ms |
| 50 ms | 130 ms | 72 ms | 2 ms |
| 100 ms | 230 ms | 115 ms | 1 ms |

- An early answer is only used for exactly the same question, and once. The question holds everything the answer depends on: the server's address, the file as the server describes it, the tracks, the limit for the bitrate and what the device can play. A title counts as known only until something in the library or in the settings of the person changes. So there is no list of cases to keep in step. What does not fit is asked again, as if nothing had been asked before.
- After two minutes an answer is too old. A question that has waited two seconds for its answer is asked again.
- Where to go on is never taken from an early answer. Whoever presses Play says it.
- Asking how to play a file starts nothing on the server: it converts only once the video is fetched. But it opens channels and streams from elsewhere for that question, and looks into files it knows nothing about. Those are never asked about beforehand.
- Away from home the first start measures the line, which takes a second or more. That is not done beforehand, because the pictures of the page would make the line look slower than it is.
- How large a converted picture may get stands in the address that the server gives us, and we write it there: `MaxWidth` and `MaxHeight`. The profile has a place for it beside the codecs to convert to, but what is there reached none of the addresses (10.11 and 12.4, with the profiles of a TV, an iPhone and an Android phone, H.264 and HEVC): a film in 4K came in 4K although 720p was set. Where the server would only repackage the picture we write nothing, because it would convert it for that. It turns a video with a note about its rotation first and then makes it smaller, so of such a file the shorter side is the width.
- Pictures are all asked for at once, and do not take turns. With six at a time and the newest first, the row in sight was full in half the time on a line of 5 Mbit/s. But those passed over while a key was held then kept the line busy for four seconds longer: a film started meanwhile had its first 2 MB after 5.6 seconds instead of 3.1, and measuring the line gave a fifth of its speed.

### When the device takes the sound away

On Android a call, another app or pulled out headphones pause the player without anyone asking. To our own code that looked like a picture that stands still, which is opened again after 15 seconds. So a player says it (`PlayerInterrupted`), and says when it may go on (`PlayerReleased`).

- It is kept apart from a pause that someone asked for, because only that one outlives everything. The player is not told to pause either: on Android that gives up the claim to the sound, and then nobody says that a call is over.
- The claim to the sound belongs to the app and not to one player, because a group often gets to its next title during a call. So whichever player is open says that it may go on, and an adapter keeps the claim while one player makes way for another. The handling that comes with Media3 (read in 1.8) gives it up together with the player, so on Android the adapter has to ask the system itself. Android and iOS share the part around the player (`ClaimingPlayer`), and each has a small program that asks (`DeviceSound`, `Sound.kt`, `Sound.swift`). Outside of a group, what had to be opened again meanwhile is an ordinary pause from then on.
- An interruption says whether it is brief. On Android a call is (`AUDIOFOCUS_LOSS_TRANSIENT`), and another app that takes over for good or pulled out headphones are not. A call also hides the app, which closes the player, so nobody is left to say that it is over. Then music asks for the sound itself when someone comes back, but only after a brief one: else it would sound from the loudspeaker because someone looked at the app.
- Whether to go on is decided where playing is decided: here, or by the group. A group is not paused, because nobody there wished for it. The official web client does the same: a pause that comes from the browser is not passed on, and once it plays again it tells the group that it is ready. The official app for Android TV has no groups. Here the device also asks not to be waited for in the meantime, and does not carry out what the group says, because playing would take the sound from the call.
- The player of a Samsung TV says neither, so nothing changes there.
- iOS has other apps go on the moment this one gives the sound back, so there that waits until nothing follows any more (`VideoPlayer.rest`). A film that is paused, or the time between two songs, would otherwise start someone's podcast. Android gives it back with each pause, and its apps wait to be asked.
- iOS says at the end of a call whether playing may go on, and that only counts for a call that began here. Headphones that are pulled out in between end it: nobody wants to hear the film from the loudspeaker then. iOS also tells of calls that come after that. Those count for nothing until someone plays again.

### The media controls of a device

Android, Linux, Windows, the Mac, iPhones and iPads each show what plays in any app, and pass on what is pressed there. One small interface (`MediaControls`) serves all of them: it is shown the whole of what plays (`NowPlaying`), and hands back what someone asked for. `ControlsLink` in `core` does the rest, so an adapter only translates. That of a computer and of iOS is the same everywhere (`HostControls`), and talks to the program around the app.

- All of them work out the place by themselves from where it was, when that was and how fast it goes. So they are told only when that would be wrong by a second or more, or when something else changes. `PlayingTitle` stays the same object for as long as it says the same, so an adapter sees at once whether the words, the length or the picture have to go over again.
- The picture goes over as the bytes of its file, and not as an address. A Mac takes no address at all. On Android and Linux an address is handed on to other programs, which would then ask the server themselves. The addresses of pictures hold no token, but they do say where someone's server is.
- Channels and running recordings have no length. `waiting` says that it should play but the picture stands still, so that nobody counts on meanwhile.
- What is asked for goes through `Entrance`, as the keys of the remote do. A media key may reach the window of the app as well as these controls. Each adapter has to see to it that such a press counts once.

| | What its adapter has to see to |
| --- | --- |
| Android on a TV (`MediaSession`, `Controls.kt`) | The picture becomes a bitmap, no length is -1, and `waiting` is buffering. Its buttons for forward and back say no distance: `skipForward` and `skipBack` do |
| Android on a phone or tablet (`MediaLibraryService`, `Outside.kt`) | The same channel as on a TV, see [Music out of sight on Android](#music-out-of-sight-on-android) |
| Linux (MPRIS, `media_controls.cc`) | It is reached over D-Bus, which the runner already is on through GTK, so it needs no dependency. The app has its name there only while something plays, so there is nothing left to read afterwards. When another copy has that name, it takes the one with the number of its process, as the standard says. The picture is written to a file that only this person can read, below `XDG_RUNTIME_DIR`. It goes with the name, and what a killed app left goes at the next start. Others ask for the place at any time, so it is worked out then, and `Seeked` is sent when they would be more than half a second off. A place asked for under another `id` than the current one is for the song before and is left. A speed of 0 means pause |
| Windows (`SystemMediaTransportControls`, `media_controls.cc`) | The picture goes over as a stream in memory. Its time line is to be told anew every 5 seconds, which the adapter does with a timer of its own. Windows says on a thread of its own what was pressed, so that goes through the messages of the window. It has nothing for the speed and the volume. Windows 11 brings a media key here whichever window is in front, ours too. Flutter had the same press as well, and the film paused and went on at once. So while something plays the runner leaves these keys to Windows and keeps them from Flutter (`GetsKeyFromWindows`). With nothing playing Flutter has them, and also Next and Previous when there is nothing to go to: Windows passes on neither then, but Previous still goes to the start of a film. Flutter for Windows has no names for these two (3.50.4). It takes their numbers for the characters ° and ±, so `remote.dart` knows them by coming without a character. When several programs have something on, Windows chooses whose a press is, and one that plays comes before one that is paused. Nothing of this is loaded before something plays, and nothing is left of an app that was killed |
| Mac, iPhone and iPad (`MPNowPlayingInfoCenter`, `MediaControls.swift`) | One file for both, in `apps/client/apple`, which each of the two Xcode projects builds. The picture becomes an image. A channel is marked as live. The distances of its two buttons for that are given beforehand, from `skipForward` and `skipBack`. The system shows them in the place of those for the next and the last title, so only a video has them. It has nothing for the volume. The app takes part only once something plays, so its start does not wait for that. With no title and nothing to press, it is not shown any more |

### What a car sees

A car draws music by itself. It asks the app for places and for what is in them, and says what someone chose. `MediaTree` in `core` answers that without a word of any system's, so that Android Auto and CarPlay can share it: `tabs`, `open` for a place, `play` for an entry, `search` and `playWish` for what someone said. It hands out what to play, from where and how, and does not play it. Whoever asked passes that on to `QueuePlayer`, so there is still one way to play.

Every entry has an ID that is a path, such as `playlist/<id>` or `play/playlist/<id>/<place>/<song>`, and says all there is to know about it. A car keeps IDs for days and the app may be ended at any time, so nothing about them is remembered. Letters are IDs by how their names begin, and lead to the group where such names are by now. All names of a long list come in one answer and are cut here: 2,000 albums take 0.3 s and 250 KB once, instead of a question for every letter, and the list is good for five minutes. The lists of artists and genres are asked for library by library. Asked for all of them, the server leaves out genres and names the writers of audiobooks among the artists, and to leave those out itself it took 5 s for 400 artists.

Jellyfin 12 compares names with a space for every sign, and 10.11 with the signs. So neither finds "Don't Stop" for "dont stop", nor "&" for "and". When nothing is called what someone said, `MediaSearch` asks once more for the longest word of it, and compares the names itself. "ACDC" for "AC/DC" is still not found.

Films, series and channels are in the tree as sound (`MediaVideos`). `asSound` makes a title one that is only listened to: the same item with the media type of a song. So all that asks whether there is something to see treats it like a song, on a page, out of sight and in the queue, and `isSoundAlone` is asked only where it is not one: in what the server is asked for (`_planSound`, `_spare`), and in what the player leaves out (`VideoPlayer.open`). It is no other way to play. The place, what is watched and what follows come from the same code as for a video.

`/Audio/{id}/stream.aac` is the sound of a file alone (`SoundSession`). It has no length and no way back, so a jump asks for it anew from there, which takes about as long as a jump in a film that is converted. Tried on 12.4: the same in pieces (`main.m3u8`) finds nothing for files with subtitles in them, and of a channel the sound alone comes in bursts of 16 s. Nor is the server told which language to take there. In these cases the video comes in pieces with a picture 160 wide. When the line breaks, a player that loads the same address again gets it from its beginning. Media3 does that by itself for all that has no length, so for this it is told to fail instead (`OneWay`), and the app asks for the right place.

"Go on" stands on two memories. `MediaMemory` knows the queue and the place on this device, and the server knows what became of it elsewhere: a title that is played and has no place was finished, because the server takes that mark away as soon as somebody begins it again. What was played after it, by its date, is over as well. Of anything under five minutes the server keeps no place and calls it played once it is left, so there the device is believed.

`MediaMemory` keeps for each person what was on last, with its place every 30 s, the playlists started here, and what the server said was heard last. Home in a car stands on that, so it does not wait for the server.

### A quality of one's own

`CustomQuality` is a codec, a number of lines and a bitrate, each of which can be missing. It is a `Quality` like the others, and written down beside them (`custom/hevc/720/3000000`), so what was chosen before stays readable. `PlaybackPlanner.findCustom` says what there can be of it for a file, and `Playback` has the server make a new picture unless the file has all of it.

- **A codec is never asked for alone.** A profile that names one codec gets it, also when the owner of the server has switched it off, and one that names several gets the first whose switch is on (10.11 and 12.4). So the wish comes first and the others behind it, and nobody goes past an owner. Nothing in the answer says which it will be. That stands in the list of versions (`master.m3u8`), and asking for that converts nothing.
- **What will come is asked, not worked out** (`QualityForecaster`): how to play the title, as if it was about to begin, and then the list of versions. What the server says there of codec and size was true in every try. It says how many bits it uses at the most and not how many it will need: at 1080p it was asked for 8 Mbit/s and made 4.3 in H.264, 1.7 in HEVC and 6.9 in AV1. So the size of the whole is a guess by codec and points (`guessSize`), or by the bits alone where the server does not know how fast the picture moves. A codec that is switched off is found out the same way, by asking for it. That needs no right to look into the dashboard. About a channel nothing is asked, because the server would tune in for it.
- **The size goes into the address**, as with the setting for everything. It is only ever a limit: with few bits the server makes fewer lines than it may, whatever the address says.
- **AV1 comes in fMP4 only.** Players that get everything else in TS name it by itself (`fmp4VideoCodecs`), and for this one wish they are another device to the server: with fMP4 for all of it, and without MP3, which has no place there. That keeps every other question as it is. Samsung's player takes no fMP4 in pieces, and of LG's nobody has seen it, so those two offer no AV1. Channels come in TS, so there it is none for anybody.
- **Who is too slow, the server or the line?** When the picture stops, the server is asked how far it is (`/Sessions`). It makes a film as fast as it can, so with a slow line it is far ahead of the picture, and when it is slow itself it is hardly ahead at all. Of a channel it is never ahead, so there its pictures a second count against those of the channel. What was too slow is remembered by how many points a second it had to make (`SlowCodecs`), because a codec that is too much for 4K may be fine for 720p. For as many points the codec in the settings counts for nothing then either: it may be the same one, or more work still, and nobody would notice a second time. H.264 is never remembered, because that is what the server makes without being asked.

- **Watching and downloads share one page** (`putQualityTogether`). It knows nothing of either: it gets the codecs, a question for those that are switched off, and one for what comes of a choice, and hands back the choice or nothing. It asks a moment after the last change, and drops an answer to anything but what is chosen now.
- **In the settings no title is meant**, so the switches are found out with any film of the server (`Library.findVideo`).
- **Two questions at once can be too many** for Jellyfin 12.4 where nothing was converted yet: both write the same note into its folder, and one of them gets a 500. So a list of versions that fails is asked for once more.

In software on a busy PC with 12 threads, 1080p goes 5.8 times as fast as it plays in AV1, 2.2 times in H.264 and 1.2 times in HEVC. So HEVC in particular can be too much for a small server.

### Titles that are on the device

`Downloads` in `core` knows what each person wants on this device, has it fetched, and answers for it when the server does not. It knows no system: a `DownloadFolder` is where things are, and a `Fetcher` brings them.

- **What is wanted is one file for each wish** (`wish-….json`), with everything the pages show of its titles and what they belong to, as the server said it. There is no list beside it that could be wrong: a file in the folder that no wish names goes, and one that is named and not there is fetched. That is looked at whenever something changes and at every start, and once more when the fetcher has stopped what is not wanted any more, because some of it may just have become whole. When the folder itself cannot be read, nothing is thrown away.
- **A `Fetcher` is told all that is still wanted, in its order, and not what has changed.** So it does not matter what the app or the system has forgotten meanwhile. `PlainFetcher` does it for as long as the app runs. What there is of a file is called after its size as well, so the rest of a file that was replaced on the server is never put behind it. A server that sends the whole file instead of the rest is noticed by where its answer begins.
- **Where a system loads files by itself, the rules stay the same** (`SystemFetcher`, `SystemSource`, `SystemLoader`). iOS stops an app soon after it went out of sight, and goes on with what it was asked to load. So a `PlainFetcher` asks a source that has iOS load each file in portions of 64 MB, up to 100 of them ahead, and hands out what has come, also what came while the app was ended. iOS has notes of its own to go on after a break, but they hold for one address and one sign-in only. A portion that is here counts whatever the address is by now, and at most the one under way is lost. An older order may end after a newer one for the same portion was given, with another sign-in or address (`Titles.swift`). It counts when it brought the portion, and what it was refused does not. The app puts them behind each other once it runs. iOS wakes it only when nothing is left to load, and makes it wait longer each time that it asks for more, so it gets that much ahead. Portions that failed are ordered again once the server hands out another one of the same file, and not before, or a server that is away would be asked a hundred times at each try. What the server makes piece by piece is not loaded that way: the server makes it only for somebody who keeps asking, and iOS asks when it likes.
- **Files are called after the server and the version**, not after the person. That is all it takes for two people to share one.
- **What does not play here comes as a copy that the server makes** (`CopyMaker`, `TitleCopy`). The rule for that is `PlaybackCapabilities` and nothing else. The server is asked as for playing, so it keeps the picture whenever this device shows it, and sound that it plays. Its address, without a person, a token or a time, is what the copy is made by and called after. So it goes on after a restart, at another address and with another token, and two people share it as well. The wish keeps the file of the server as it was, with all its tracks, and beside it what came instead.
- **A smaller one is the same kind of copy** (`DownloadWish.quality`, `TitleCopy.quality`). What was chosen is only one more thing that the server is asked with, so it is in the address, and with that in the name of the file. That alone keeps two qualities apart and lets two people share one. A file that is enough as it is (`Quality.isMetBy`) is no copy. For whoever chooses nothing the questions are the same as before, to the letter, and nothing new is written down.
- **What was promised is not what came.** The server is asked for the list of versions beforehand (`promised`), which says what it would make then. Its owner can switch a codec off before the turn of a film comes, and the same address gives another one. So the head of the first pieces is read, which has the codec and the size (`PieceFile.facts`), and the bitrate follows from the whole file. That goes to every wish which names the file (`Downloads._keepMade`).
- **What nobody has said yes to yet is a draft** (`OfferDraft`), and the sheet only shows it. It keeps every answer of the server by the quality that it was asked with, so going back and forth asks nothing twice, and a late answer never takes the place of what was chosen since. While it is asked, the size is worked out here, as the guess that the server's answer uses too. What the page of Custom says comes from the same answers, so nothing is asked again when it is used. Once somebody sees the list of a title by itself, the draft asks about each of its qualities, one after the other (`askAhead`). That is two small questions for each and no conversion. For a season it would be hundreds, so there the guesses stay. The rule for when the sheet comes at all is there as well (`isWorthAsking`).
- **What is replaced stays in the wish** (`DownloadWish.replaced`) until the same title is here in the other quality. It is named, so it is not thrown away, and never ordered, so it is not fetched. A page asks `PersonDownloads.listHere` what plays of a wish, and gets either.
- **The copy is the server's HLS in fMP4, put into one file here** (`PieceFile`). Each piece goes behind the last one, with a note of how far it is, and the list of all samples is written last. That makes an ordinary MP4 with an exact length and exact jumps. The list also says of AAC that each bit of sound needs the one before it. Without that, Apple's player takes the beginning for a lead-in and lets all sound come 44 ms too early. `stream.mp4` of the server calls HEVC `hev1`, which Apple's player refuses, has no length, and after a break begins anew. Apple's own way to download HLS is only on Apple's devices, and leaves no file.
- **After a break the server begins anew, and does not say where.** Its first pictures follow each other too fast, sound sets in late, and with some files everything is a picture later than before. So one goes back by a piece, finds the pictures again by how many bytes each has, and goes on behind the last one (`PieceJoiner`). The server divides sound in other places than before, so a piece only stays out when nothing in it is new, not even a single bit of sound. It also cuts pictures elsewhere and may need more pieces than it has listed, so a copy is only over once it is as long as its list, and never because the numbers of that ran out. A break costs a second or two. When the server makes the copy in another way by now, it begins anew. What it guesses anew each time, such as a bitrate, does not count as another way.
- **Before each conversion the last byte of the original is asked for.** Under the same address the server converts whatever file it has by now, and two releases of one film can look the same to a decoder.
- **The server is told when it can stop**, also after a break and for what the last run of the app left behind. Otherwise a whole film would stay in its folder for a day. When it cannot be told, that is written down (`ConversionEnds`) and told once it is back, also when nobody wants the title any more. It is asked under a device ID of its own, because it ends what it converts for a device when that plays something else.
- **A copy has the sound of one track.** That is the one the player would begin with. For another track the video comes from the server, and without it the copy goes on with its own.
- **The numbers of tracks do not last.** Jellyfin counts files beside a video first, so a subtitle file that is added gives all others another number, while the video is the same. Whenever the server tells of a title that is here, the wish takes over its numbers (`recount`), with the one inside the copy, and the subtitles are fetched anew, because they are kept by number.
- **`HereClient` is a `JellyfinClient`.** Pages and the player ask it as always. For a title that is here it asks the server for a second and then answers from the wish. A question that fails makes it ask the server for the time, and only when that fails as well does the server count as away: every change between the two has all lists load again, so one list that is broken there would have gone on for ever. While the server is away it answers at once, and looks every 5 seconds at the most whether it is back. Lists only have what is here then, so they have to load again afterwards. Nothing else in the app needs to know.
- **The planner looks here first**, so a title on the device plays without a question to the server. Only subtitles that the server has to draw into the picture still need it. Without it the film plays without them, and with it the chosen quality counts.
- **What is here of the title that is on depends on its version and its tracks** (`Playback.fileHere`), not on the title alone. A list that offers the file of another version, or a copy with other sound, would offer something that then comes from the server after all. So each version is asked for as if it was about to begin, with the tracks that are on, and only one that needs no server is offered.
- **What somebody watches goes through the same `HereClient`** and is taken down as a `WatchNote`, by the rules of the server: from 5 % on there is a place, from 90 % on it is watched, nothing under five minutes has a place, and an audiobook has five minutes at both ends. A server can have other limits, which it tells administrators only.
- **Told is by time.** Before it tells anything, the client asks what the server knows of the title, and what the clock of the server says. A note is moved by as much as the two clocks differ, and only a later one is told, with its date (`UserItems/{id}/UserData`). A favourite has no date, so what was chosen here holds. A 404 is no word that a title is gone, because some proxies say it while the server behind them starts.
- **A list by IDs also has the titles of libraries that were taken from someone**, on Jellyfin 10.11 and 12.4. Only the title by itself is refused then. So whenever the libraries of a person have changed, one title of each album, season or film is asked for by itself. For a limit by age the list is right, but nobody says whether a missing title was deleted, so it goes.

On this PC, from a Jellyfin with 20,000 songs, 490 songs of 50 albums are here after 4.6 s, and the app knows them again within 0.3 s of a start. A film of 93 MB breaks off in the middle, goes on from there with a new app, and is the same byte for byte.

### Downloads on a phone

`TitleKeeping` is what a system has to have for that: folders, a `Fetcher`, and a way to go on without a page. It is null on TVs and computers, and nothing of downloads is made there, not even an object. `DownloadKeeper` stands between it and `Downloads`, whoever is watching. It says how far everything is once a second at the most, tells what a server has missed, and looks every five seconds for one that is away while somebody looks at the app.

- **Nothing comes before the first page.** What is here is read a second after the start. Only for somebody who has something here is the server looked for first, for a second at the most, and when it is not there, the folder is read at once. The store knows whether they have (`has_downloads`), because the folder would have to be read for that.
- **Dart fetches, Android only lets it.** The same `PlainFetcher` runs everywhere, and `Titles.kt` keeps the program for it. That leaves one set of rules for breaks, for room and for copies. Android's own `DownloadManager` could not make those copies, and its files would not be ours.
- **Room is counted where a file is.** A card is chosen just when the phone is full, with a film half on it. The room of the card says nothing about the rest of that film as long as it goes behind what is on the phone. So the folder is asked about that very file, and when there is no more room, it takes along what there is of it to the place that was chosen (`DownloadFolder.move`).
- **What is on a card is written down in the device** (`CardNotes`). What is wanted and not there is fetched, so without that a card that is out for an evening would come once more, all of it onto the phone, when files go there by then.
- **How long a program may go on is another thing on each Android:**

| Android | What keeps it | What brings it back |
| --- | --- | --- |
| 14 and later | A [job that somebody has started](https://developer.android.com/develop/background-work/background-tasks/uidt) (`setUserInitiated`). It has no limit in time | The same job, also after a restart |
| 12 and 13 | A service in front (`dataSync`) | An ordinary job. A service in front may not begin without a page there, so that one goes on for the ten minutes of a job at a time |
| Before | The same service | The same job, with the service |

- A job that somebody has started may only be made while they look. What was made otherwise, such as after a restart, takes the ordinary way until the page is there again. Telling Android of a job once more ends the one that runs, so that is only done for another kind of network. One that waits is another matter: each time that nothing came of it, Android waits twice as long, up to five hours. When Dart fetches meanwhile, because somebody has opened the app, the job is told anew and begins at once. Otherwise nothing would keep the program when they put it away again.
- When the phone ends the program, the job brings it back, after half a minute. The service does not come back by itself (`START_NOT_STICKY`): it would stand there before anybody knows what to show, which ended the program once more on Android 11.
- **Two jobs tell a server what it has missed.** Android keeps an ordinary job back for hours on mobile data and on battery, even one for any network. A quick one (`setExpedited`) runs with the first network. But it may not be tried again later: one with a delay is written down, and thrown away when the phone starts (`An expedited job cannot have a time delay`). So the quick one is tried once, and when the server does not answer then, a patient one takes over.
- **Nobody waits for a server that is away.** A list by the server says so in place of what it would have, and comes again by `session.changes` once it is back.
- **Two people with a PIN and one phone:** the line of the phone is seen by everybody, so it has titles only for people without a PIN.
- **Names are drawn smaller before they are cut off** (`FittedLine`), down to about two thirds, where a line cannot be two. At twice the size of text, "On this phone" was "On this…".

Measured on emulators (2 GB of memory, a server on this PC): a film of 2 GB came whole with the app swiped away, plane mode in its middle, and a restart. A favourite marked in plane mode was told 1.6 s after there was a network again, over Wi-Fi and over mobile data, and the program was gone afterwards. On Android 11 that took 1.7 s, also after a restart.

Starts on the same emulator, while this PC did other work as well, so the least of ten counts more than the middle:

| With something on the phone | First frame | First page | First picture |
| --- | --- | --- | --- |
| The server is there | 372 ms | 514 ms | 775 ms |
| It says nothing | 285 ms | 410 ms | 1,584 ms, on the page On this phone |
| Plane mode | 295 ms | 448 ms | 665 ms, on the page On this phone |

For somebody with nothing on the phone nothing changed, before and after in turns: 43 starts (first picture at the least 628 > 627 ms), and 144 pages (page 31 > 29 ms, content 89 > 87, first picture 148 > 133 in the middle).

### The icon of the app

`tool/icon.json` has its shape, its six sets of colours and the name as a path, and nothing else has them. `tool/make_icons.py` makes every file from that: the drawings of Android, the layers for Apple, the pictures for Windows, Linux, macOS, Samsung and LG, `docs/icon.svg`, and `app_icon.dart` for the app itself. `tool/check.sh` compares them all. Pictures are not drawn again for that, because two versions of a program never draw exactly the same. Each has a line in it instead with the checksum of what it was made from.

Shared code asks a small port, `IconChoice`, which is null where the icon is part of what is installed. Whether the choice lasts is one of its facts, because the page says so. The page itself is the grid that also shows people (`FaceGrid`).

- **Android** has a door to the same page for each icon, an [`activity-alias`](https://developer.android.com/guide/topics/manifest/activity-alias-element), and one of them is open. The system keeps which one, by its name, also through an update, so the app keeps nothing itself. It also means that no door may ever go or be renamed: whoever had chosen it would find no app at all.
  - **Android takes the page away together with the door that it came by**, although the program goes on (read in `ActivityManagerService`, and tried). So the host opens the page anew by the new door before it closes the old one. Flutter's engine belongs to the program and not to the page, so everything is where it was, and music goes on. For half a second the page slides in.
  - Links, the car and the media buttons lead to the page or the service and not to a door, so they do not notice. The new copy after an update opens by the door too. Otherwise the system would take that for another page than the one from the home screen.
  - The icons are drawings and not pictures. All six take 110 kB, with the wide ones for a TV. The start is as quick as before: 303 ms instead of 301 on the emulator of a TV, the middle of 25 starts each. The icon is asked for only once somebody opens the settings.
  - With the shape of a circle Android promises 66 of the 72 points of an icon. A test measures that every fin stays inside of that, also on a TV, where the name takes some of the room.
- **iPhone and iPad** have the others as [alternate icons](https://developer.apple.com/documentation/xcode/configuring-your-app-to-use-alternate-app-icons) in the package. iOS keeps the choice and tells people about it in a message of its own, which nobody can turn off. Before iOS 26 an icon is a picture of 1024 points, which Xcode adds for each of them. So the package is 16 MB instead of 10.
- **A Mac** shows another one in the Dock [while the app is open](https://developer.apple.com/documentation/appkit/nsapplication/applicationiconimage). For good it would have to be written into the app, which breaks the signature, or be drawn by a plug-in for the Dock, which wants a certificate.
- **Windows** shows the icon of a window on the taskbar only as long as no entry of the Start menu has the ID of the app, and ours has. Then the icon of that entry counts, and it is read when the first window with that ID comes. So the runner changes the entry, and gives its window another ID for three seconds. Windows needs up to one of them to learn of a changed entry (tried on Windows 11). The installer makes the entry anew, and a copy that was only unpacked has the same settings but no entry. So every start looks whether the entry has the chosen icon. What is pinned to the taskbar is a copy that Windows never reads again, not even after a restart.
- **Linux** can say it for a window on X11 only. Wayland has a [young protocol](https://wayland.app/protocols/xdg-toplevel-icon-v1) for that, but it wants a part of the window that GTK 3 keeps to itself. What a desktop on X11 makes of it differs, so the runner says which one manages the windows:
  - **GNOME** shows the icon of the installed app, or a general one when there is none, so nothing is offered there. Up to version 43 it did look at the window of an app that is not installed. That is not worth a rule of its own.
  - **KDE** shows the icon of the window until the app is in its menu. With an entry from Gear Lever the taskbar has the first icon and the title bar the chosen one. With an entry that has the ID of the app for its name, as in a package, both have the first. Whether there is an entry could only be told by reading all of them, so the page says it instead.
- **A Samsung TV** shows the icon that stands in the manifest of the package, and has no function to change it. The app shows its icon nowhere else, so a choice would do nothing at all. It is left out.
- **Where this has run:** emulators with Android 7.1, 11 and 16 and one of a TV, the simulator of an iPhone, a Mac with macOS 26, a virtual Windows 11, and Linux on X11 with GNOME 46 and KDE Plasma 5.27. On all of them the icon changed as said above and the app stayed open. Not tried: a real phone or TV, a Fire TV, an iPad, a car, Windows 10, and whether iOS keeps the choice through an update.

### Samsung specifics

Measured on the Frame unless a source is named.

| Finding | Consequence |
| --- | --- |
| The public player plays recorded and live HLS with an ordinary certificate | This is our player. No partner certificate is needed |
| It rejects HLS with fMP4 segments, for H.264 and HEVC alike | Ask Jellyfin for MPEG-TS segments on this TV. 4K HDR10 HEVC works that way |
| DTS and TrueHD are rejected | The server converts the audio only, and the video is untouched |
| Its list of audio tracks leaves out DTS and TrueHD | A track is counted among those it lists, not among those in the file |
| Samsung's `video_player_videohole` seeks to zero and sets a speed on every play, which fails on live streams. Calling the player underneath it works | We use the plugin's lower layer and leave out its controller |
| Samsung's newer plugin (`video_player_avplay`) needs a partner certificate for any HLS, [according to its maintainers](https://github.com/flutter-tizen/plugins/issues/1206) | Not used |
| Drawing video into Flutter's own window keeps the remote working during playback. Another project used a second window and lost it | Always one window |
| The TV's Wi-Fi swung between 5 and 128 Mbps within seconds, and 4K at 25 Mbps stalled | Measure the connection, buffer deeply, and step the bitrate down after repeated stalls |
| The player accepts only a cookie and a user agent as headers (plugin documentation) | Media URLs carry the token as a query parameter |
| The player stretches the picture over whatever area it is given | We work out the right shape and paint the black bars ourselves |
| Seeks take about a second, but one in roughly sixty never finished | After 10 seconds the video is opened again at the target, at the same quality |
| When a proxy between the TV and the server writes the names of all headers in lower case, as HAProxy does, it plays a file but refuses every jump in it. One such name alone does no harm | With the first jump the server repackages the file. Someone the server does not allow that cannot jump there |
| The interface follows the TV's current screen mode, 50 or 60 frames per second | Judge smoothness by dropped frames, not by a fixed rate |
| It can pause and seek in an HLS stream that is still growing, in 0.35 to 1 second | Channels and running recordings are rewound by the player itself |
| Told to play a growing stream, it stands still for 6 seconds. Told to seek straight after, it starts in 0.4 seconds | Always play, then seek, also to the very beginning |
| A growing stream with more than a few pieces opens 12 seconds before its end, whatever the playlist asks for | A running recording is moved to its beginning explicitly |
| It does not say how much video it has waiting, nor how fast it comes in: `player_get_streaming_download_progress` is not implemented, and `player_get_video_stream_info` answers with a bitrate of 99999999. `/proc/net/dev` counts every byte that comes in, and the player loads whole pieces, resting once it has six times the longest | "Coming in" is read from that table, and `BufferGauge` works out the buffer from it |
| Of a whole file it takes 46 MB or 26 seconds, whichever is less, and leaves the rest waiting in the connection, where `/proc/net/tcp` shows it: 1 to 2.5 MB all the time, and nothing as soon as the line is too slow. So measured with films of 4 and 26 Mbps, which went on for 26 and 14 seconds without a connection | While something waits, the buffer is full. From then on `FileGauge` counts what comes in and what is played, at the average bitrate of the file. Compared with how long the picture really went on, it was wrong by less than a second with these films, which need the same all the time. Others have busy and quiet scenes, and "full" can then be 15 seconds as well as 30 when it says 20. Once it has counted as much as the player has room for, it says nothing until the player is full again or empty |
| Of a finished video in pieces it asks for the next one when it has about 19 seconds left, whatever the bitrate and the length of the pieces: between 17.7 and 21.2 in one video or another, and in the same one always about the same. What is seen of it is then the same as when the line is dead: nothing comes in | `PieceGauge` counts what comes in between two limits, for scenes that need more or less than others. When a piece begins to come at such a moment after a rest, and the count allows it, that says exactly how much there is. A pattern of several that goes on for long enough counts for more than the count. Pieces that come one by one because the server is slow look the same, so all of this needs to know how far the server is, which it says only to someone who opens the information. It says nothing while the limits are too far apart. On recordings from the TV it was wrong by up to 1.2 seconds, and with made-up lines of all kinds by less than 4 in nine of ten looks |
| It loads the first piece of a list before it goes to the place it is sent to, wherever the list says to begin. On a line of 3.5 Mbps that took 7.4 seconds, 4.7 of them because the server had to begin at the start of the film | A quality that is changed while a film plays comes with a list that begins at the right piece (`PieceSession`) |
| It wants 15 seconds of video before it shows a picture, also after each jump and after it ran dry, unless told otherwise with `player_set_streaming_buffering_time`. With 3 seconds for the start and 5 for the rest, a large film starts in 0.6 seconds instead of 1.2, and a jump in it takes 0.7 instead of 0.9. On a line 1.4 times as fast as the film needs, a jump takes 6 seconds instead of 13, and a film that ran dry goes on after 4 instead of 11. Growing streams are there 0.1 to 0.3 seconds after opening | Every video is opened with these two. Channels and running recordings go on after 3 seconds as well, because more of them comes only with time. The player counts a jump as running dry: with 15 seconds, jumps on such a line took longer than the 10 after which the client opens the film again. Where there is no lower quality to go to, a line slower than the film gets up to 30 seconds to bring them |
| It calls back on the thread that draws, and a question asked in there waits like any other: the size and the tracks when it is ready, a pause at the end | A callback only says what happened. Everything is asked on the player's own thread after that (`ffi_describe`) |
| Two at once slow the whole TV down while the first is still closing, see above | The next one waits for the end of the last one |
| Whoever calls it waits until it is done, even with the question where it is: up to 1.6 seconds for a jump, and on a slow line 5 to 49. Called from the thread that draws, that stops the whole screen and the remote | Every player is called from an isolate of its own, in order (`PlayerLine`). Calls of more than 0.25 seconds are in the log |
| In transport streams and FLV files, which have no index, a jump on such a line takes 25 seconds. Right after opening it holds the player for 82 seconds, whatever it is told meanwhile. Until then that player loads the file to its end, and the next one gets nothing | One that goes on in the middle is repackaged by the server from the start: there after 2.5 to 3.5 seconds instead of 26 to 50. So is one in which someone jumps within the first 10 seconds: there after 3.6 seconds instead of 11, and on a fast line after 3 instead of 2.6. Later it is after a jump of 5 seconds, and an FLV file, which the player reads from the beginning up to there, with the first jump. Neither happens when the server would have to convert the picture for that, as with MPEG-2 |
| Channels with a key frame every 10 seconds still need 16 to 25 seconds, because the server cannot cut the video anywhere else | Such a channel is given a minute to open |
| An endless MPEG-TS stream took 15 seconds to start | Channels are asked for as HLS |
| Building every card again and cutting every text to its box cost pictures while a key was held: 1.7 of 100 came late in the guide, and 0.3 after both were gone | A step builds only the two cards whose highlight changes (`Kept`). A text is cut only where it sticks out |
| It draws with Impeller, Flutter's newer renderer, which turns letters over that reach behind the eye in a tilted sign, and smears them across the screen | Such letters are left out. `flutter test --enable-impeller` shows on a PC what the TV shows |

**Fallback:** a converter inside the app can read a live HLS stream and hand the player one continuous stream over loopback. It works on the Frame. Native HLS works too, so this stays in reserve for older or newer models that behave differently.

### What a Samsung TV says about itself

All of this works with an ordinary certificate.

| Question | Where the answer comes from |
| --- | --- |
| Codec, size, frame rate and bit depth | `ri_get_capable_video_category_id` in `libtv-resource-information.so.1`, the library behind Samsung's own Android layer. On the Frame it agreed with every one of 58 test files |
| Sound | `ri_is_supported_audio_codec` in the same library |
| Whether the screen shows HDR, and how wide it is | The system keys `com.samsung/featureconf/hdr_support` and `panel_resolution_width` |
| What is on the screen right now | `avoc_get_hdr_type` in `libavoc.so`: SDR, HDR10, HLG or HDR10+, correct 20 ms after the picture moves |

These libraries are not part of the public API, so nothing depends on them:

- The answers count only when the library knows HEVC and AAC and refuses a codec that does not exist.
- If the app does not survive asking twice, it stops asking until the TV's software changes.
- Asking takes about half a second of the start, so the answers are kept until the TV's software or the app changes.
- Without answers the app goes by what Samsung publishes for all TVs since 2021, limited by the width of the screen, and assumes HDR. A Full HD screen is sent Full HD. The check while playing then finds what was wrong.

A few things cannot be asked for, or the TV answers them wrongly. They are fixed in `tizen_capabilities.dart`:

| Finding on the Frame | Rule |
| --- | --- |
| FLAC plays although the library says no, and TrueHD is refused although it says yes | FLAC is played, TrueHD is converted |
| Dolby Vision 5 is accepted and shown with wrong colours, in HEVC and AV1. Samsung TVs have no Dolby Vision | Always converted |
| Dolby Vision 7, 8, 10.1 and 10.4 show their HDR10, HDR10+ or HLG part | Played as they are |
| MP4 files labelled `dvh1` or `dvhe` are refused | The server repackages them and leaves the video alone |
| HDR10 in VP9 plays in pale, ordinary colours | Found while playing and converted. The screen is asked twice, a second of video apart. This may be different on other models |
| HEVC with full colour (4:4:4) is accepted and does not play | Always converted |
| Containers | The list Samsung publishes |

The server converts HDR to ordinary colours well only when tone mapping is turned on for its graphics chip. It is off by default there, and Dolby Vision 5 then comes out in green and purple. When the server converts Dolby Vision 5 it marks the picture as full range, which the TV overlooks: the contrast is slightly too strong.

### LG specifics

The app was first on a TV on 26 December 2026, an OLED of 2025 with webOS 11.2.0. "On the TV" is what was seen there. "Pretended" means that the packaged app ran on a PC, with stand-ins for the parts of the TV ([webos_on_pc.sh](../tool/device/webos_on_pc.sh)). That shows what LG's engine makes of a button, not that a TV sends it.

| Finding | Consequence |
| --- | --- |
| LG's kit comes with Flutter 3.47.9, older than the ones that build everything else | The code keeps to what all of them know. `tool/check.sh` finds what this one lacks, once `tool/setup.sh webos` has been run. The packages have a lock file of their own, `apps/client/webos/pubspec.lock` |
| For the first TVs with webOS 26 LG has an engine only in Flutter 3.38.10 | `WEBOS_NDK_VERSION=11.2.0 tool/build_webos.sh` builds the same code with that one. Three things have another name there, and `tool/toolchain/webos_older_flutter.sh` writes those into the copy that is built. All that is lost is the weight of the letters in styled subtitles, which goes to the next hundred. `tool/check.sh` analyses that copy, too, where this kit was set up |
| The compiler comes in LG's NDK, whose contract every person has to accept, and which nobody may hand on ([its page](https://github.com/lg-flutter-webos/ndk)) | It is in no image and not in this repository, and GitHub does not build this app. `tool/setup.sh webos` stops before it until someone has agreed |
| An engine belongs to a version of the NDK: 11.2 and 11.4 for webOS 26, 12.0 and later for webOS 27. LG's store takes only packages of an NDK that ends in `.0.0` ([LG](https://github.com/lg-flutter-webos/artifacts)) | We build with 11.4.0. `WEBOS_NDK_VERSION=12.0.0` or `11.2.0` builds the others from the same code |
| Owners say that TVs with webOS 26 call themselves 11.0 to 11.2, as of December 2026. By what `readelf` lists, the package made with 11.4 asks such a TV for the same libraries as LG's own first example made with 11.2, in no newer version, and beyond that example only for a dozen old functions of the C and C++ libraries and one for the TV's log. Pretended: it also takes the same parts of the window system, in the same versions. On the TV: the package made with 11.2 opens and has its first picture after 0.3 seconds. The one made with 11.4 was not tried there | The package made with 11.2 comes first on a TV older than 11.4 |
| Pretended: the engine for webOS 27 asks for the third version of the TV's window protocol and for the library of a Mali graphics chip, and ends where either is missing. The one for webOS 26 asks for neither | The package for webOS 26 is the one to try first, on every TV |
| On a TV with webOS 11.0, the first of webOS 26, somebody's app was gone before it had a window, and nothing said why ([LG](https://github.com/lg-flutter-webos/flutter-webos/issues/8)). A TV from a shop keeps its log to itself, and a release build writes no other. Pretended: an engine that wants a newer window protocol than the TV has ends just like that. On the TV: its log keeps what the app prints, too, and Wayland writes down nothing | A development build writes down what the program, LG's engine and Wayland say, and by which signal it ended, in `appdata/log/<ID>` of the folder it is installed in. The real app does not. With `WINDOW_LOG=yes tool/build_webos.sh` all that the app and the TV say to each other about the window is in there too, with the version of everything the TV offers |
| The programs in the package want glibc 2.38 and the libstdc++ of GCC 13, and so does LG's own first example | `/lib/ld-linux.so.3 --version` says what a TV has |
| Pretended: with LG's kit for 11.2 the app was gone as soon as somebody hung up while it still wrote to them, as the TV's player may at every jump in what the app hands on to it. Nobody ignores `SIGPIPE` there. With the kit for 11.4 the app stays | `main.cc` ignores it, with every kit |
| The Back button arrives as Escape, but only with `disableBackHistoryAPI` in `appinfo.json`, and from NDK 11.4 on. Otherwise the TV offers to end the app on every page ([LG's plugin](https://github.com/lg-flutter-webos/plugins/tree/main/packages/webos_navigation), and [LG in October](https://github.com/lg-flutter-webos/flutter-webos/issues/12)). What makes the difference is in LG's open runner: from 11.4 on it gives the window the property `_WEBOS_ACCESS_POLICY_KEYS_BACK`, as programs for older TVs do with [SDL](https://github.com/webosbrew/SDL-webOS). Pretended: Back arrives, with either kit. On the TV: it does, with the package made with 11.2, although LG says otherwise for that kit | `main.cc` gives the window that property itself, so that it is there with every kit. The app takes Escape for Back, once nothing on the page has used the press, such as the screensaver. On its first page it asks by itself |
| Pretended: the coloured buttons, the digits, the channel buttons, play, pause, stop, forward and rewind arrive under Flutter's own names for them. So do those for the volume, if a TV hands them on, which has to be seen on a real one | Nothing of our own is needed for the remote. The coloured ones do nothing, as on other TVs. LG's newest remotes lack digits, play, pause and more ([LG](https://webostv.developer.lge.com/develop/guides/magic-remote)), so nothing may need them |
| Pretended: the engine draws with Skia, and with Impeller when it is told to with `ares-launch org.everyfin -p '{"engine-switches":{"enable-impeller":true}}'` | Skia, until both were measured on a TV |
| A text field of Flutter opens the TV's keyboard. Our own does not need it | The app uses its own keyboard, as on Samsung TVs |
| On the TV: the pointer of the remote, its click and its wheel arrive as those of a mouse, and the pointer goes with the next arrow button. Pretended: the engine leaves drawing the arrow to the TV, and hides it when the app asks for no pointer. LG wants everything to light up under it and to be pressed there ([LG](https://webostv.developer.lge.com/distribute/app-self-checklist)) | The code for the mouse does it (`isPointedAt`), without what is only of use at a desk (`Hands.near`): marking, collecting, a bar beside lists, an arrow for going back, and playing by a click on a picture. OK is the same button with and without the pointer, so it does the same. Held down it opens the menu, because there is no second button |
| Pretended: with another app in front the app is `paused`, and `resumed` afterwards. Started again meanwhile, it stays the same one. It ends by itself after "Close", and when the TV closes it. A TV that says on its bus that it is in standby changes nothing by that | The same as on the other TVs. For standby the app follows `getPowerState` of `com.webos.service.tvpower`, as open projects for LG do: "Active Standby", "Suspend" and "Power Off" count as if its window was gone (`hasWindow`), so it lets go of the server, and loads anew afterwards. Pretended: it does. On the TV: it refuses this to an app. LG's own engine follows `power2/getPowerState` of the same service in the name of each app, so the app does as well. What a TV says there has yet to be seen. Without it the app hears of standby only if it is stopped |
| Of LG's own plugins several come under "LG Electronics Proprietary" or without a licence. Of its `video_player` two files for the log do, and the rest is BSD | None of them is in the app. What they reach, we ask for ourselves. How `films.cc` uses the places is after `video_player`, and says so |
| LG's plugins play everything through the TV's library `libNDL_media.so.1`: an address and JSON go in, and events in JSON come out. It has five places for films, and which one a call is about is a setting for the whole program ([LG](https://github.com/lg-flutter-webos/plugins/tree/main/packages/video_player)) | `films.cc` asks it on a thread of its own, one thing after the other, and is not much more than that. Everything else is in Dart. Nobody waits longer than 10 seconds for an answer, and the log of a development build has how long each took. The library is looked for while the app runs, so that the app also opens without it |
| Films lie behind the app, in a window that LG's engine makes when it is asked over `webos/exported_windows`. Somebody's TV froze when that window went before the film in it, in some cases until its plug was pulled ([LG](https://github.com/lg-flutter-webos/plugins/issues/4)) | There is one window, and it stays. The app leaves a hole in its picture (`"transparent": true` in `appinfo.json`). A film is told to go, and only once the TV says `unloadCompleted` it counts as gone, also after a no. Until then neither its window nor its place goes to anybody else: what a TV says names the place, and would be taken for the next film. That one has another place, and waits only when all five are taken, for 10 seconds at most. An app that ends waits for its films first, for 3 seconds at most, and tells none twice to go |
| Pretended: LG's engine tells the TV the area to cut out twice, the second time as the size of the whole film ([protocol](https://github.com/webosose/webos-wayland-extensions/blob/master/protocol/webos-foreign.xml)). So a zoomed picture may come out of shape | Films are shown whole. Development builds offer the other sizes too, to see what a TV makes of them |
| The TV says that a film is over up to a second before the end of it is seen ([LG's media pipeline](https://github.com/webosose/g-media-pipeline)) | So does the app wait for what is left, but not longer than that second |
| Nobody has said whether the TV can jump in a list of pieces that still grows | A channel is opened at the server's own address. For each jump it is opened again there, with a list of our own |
| On the TV: after a jump the library goes on naming the old place, also after `seekDone` and `bufferingEnd`, until the first `currentTime` from the new one. When a film begins in its middle, it names the beginning, while a `currentTime` before `loadCompleted` has the right place | Until the TV has named a time from there, a film counts as being where it was sent. Taken at its word, the library had every longer jump end with the server repackaging the file |
| On the TV: `getStatus` of `com.webos.service.videooutput` tells an app what the screen shows of its film: `HDR10`, `HLG` or `DolbyVision`, and the sizes. `getSystemSettings` of `com.webos.settingsservice`, from which [hyperion-webos](https://github.com/webosbrew/hyperion-webos) reads it as a service with more rights, is refused where it is about the picture. The volume of one video is a call of `com.webos.media` in the open webOS | The first and the last are asked, and neither again once the TV has refused it. What it shows is asked once for each picture, and every two seconds for as long as it is no kind of HDR. `none` counts as not knowing: the app would have a film in HDR converted because of it, and nobody has seen a TV say it of one |
| The plugin that chooses the sound numbers it in the order of the file | So do we. To be seen on a TV |
| Every question to a service of the TV needs a permission that is named in `requiredACG` of `appinfo.json`. LG's kit always writes that list, and a TV with webOS 26 or later refuses what is not on it ([LG](https://webostv.developer.lge.com/develop/guides/acg-guide)) | `TvServices` asks over the channel that LG's engine has for that, waits 2 seconds at most, and takes a refusal for no answer: nothing in the app needs one. A development build writes down every answer and refusal (`webos_report.dart`). `WITHOUT_PERMISSIONS=yes tool/build_webos.sh` leaves the list out, to see what a TV says then |
| A TV says what its screen shows (`tv.model.supportHDR`, `tv.config.supportDolbyHDRContents`, `tv.hw.panelResolution`), but not what it decodes. LG publishes [that](https://webostv.developer.lge.com/develop/specifications/video-audio-260), by the size of the screen. DTS depends on the year of the TV, and what it tells players at its sockets gives it away (`tv.model.edidType`). On the TV: this one is refused to an app, and a question with a refused name in it is refused as a whole. All the others are answered | Each name is a question of its own, side by side with the others, so a no costs only that one value. Where the TV does not say, DTS is a no. `webosCapabilities` puts both together. Without an answer it is what every one of them plays, in 1080p and without HDR |
| Pretended: a C library with no `TZ` takes UTC for the time of the TV. `com.palm.systemservice/time/getSystemTime` says where the TV is, by name and by its distance to UTC | The name counts where the TV has the rules for it, else the distance (`tv_place.dart`). Then summer time comes with the next start |
| The engine hands on the language of the TV by itself | Nothing of our own is needed |
| The engine makes the window as large as `resolution` in `appinfo.json` says. Pretended: 3840x2160 works, and takes half as much memory again | 1920x1080, as on the other TVs. `WINDOW_SIZE=3840x2160 tool/build_webos.sh` is for trying it on a TV |
| Until the first page is drawn, the TV shows the picture named in `splashBackground` | `tool/make_icons.py` draws it: the icon on the background of the app |
| LG's own `connection_manager` says there is no network as soon as the internet is missing. A server at home is there all the same | The app does not ask the TV about its network. Whatever failed tries again by itself. Pretended: 20 seconds after the network came back, a page that had failed was there |
| A TV takes an app from LG's store or from a computer, and never from another app. The store brings new versions by itself | The settings say that a new version is out, and nothing more (`VersionTold`) |
| The data of the app lies in a folder inside the one it is installed in ([the kit](https://github.com/lg-flutter-webos/flutter-webos)) | Whether sign-ins outlast a new version is the first thing to find out on a TV. If they do not, an absolute path for `FLUTTER_APPDATA_HOME` in `webos/meta/flutter-conf.json` moves them. A development build says which places can hold them |

The player is tried in four ways. All but the last take a stand-in for the TV's library, and prove what the app does and not what a TV does:

- `test/webos_films_test.dart` has `films.cc` and the rest of the player against a library that answers late, twice, with a no, or never.
- `tool/test_players.sh` has it keep the promises of a player with mpv behind the names of LG's library.
- `tool/test_webos_player.sh` packs the same promises and their videos into an app of its own. On the pretended TV (`REAL_FILMS=yes`) that keeps all but the one about HDR, which only a TV can say.
- The same app on a TV. Its log has all that the TV was asked and said.

What of LG's ends up in the package: the engine and its two libraries from LG's `artifacts`, which names the open parts in them (BSD, Apache, MIT) but gives no licence for the whole, and the program around the app, which is BSD like the kit, with nlohmann's JSON (MIT). What the engine has from Sony's [flutter-embedded-linux](https://github.com/sony/flutter-embedded-linux) is under the terms of the kit, which names Sony too. The other open parts in it are those of every Flutter engine, and are in the list that Flutter makes for the app. Before a package goes to anybody else, LG has to say that the engine may be handed on.

### Linux specifics

The window is made by a small program in C++ (`apps/client/linux/runner`), which started as Flutter's template and uses GTK 3 as that does. It also answers what Dart cannot find out or do by itself, over one channel.

- **It is built in a container** with Ubuntu 22.04, because a program does not run on systems older than the one it was built on. So it runs from Ubuntu 22.04, Debian 12 and other systems with glibc 2.34 on, whatever the PC has that builds it.
- **One file to hand out** is an AppImage: a program that opens a file system lying behind itself, and starts what it finds there. `tool/toolchain/appimage.sh` puts it together from the app and the part that opens it, which comes from the AppImage project by version and checksum. The tools of that project were left out. They would only do what these few lines do, and one of them brings libraries along that belong to the system. Its content is packed with zstd, 43 MB into 17, and the first page comes about 15 ms later than out of a folder.
- **GTK is not in there.** It would have to come with its themes, input methods and ways to open files, and those have to be of the same version. Every desktop for which this app makes sense has it.
- **What the system lacks** is said by `AppRun`, a script. It only looks once the app has ended with an error, because looking costs time and few need it. What opens the file needs FUSE, and is started before anything of ours. So without that nothing of ours can say anything. It can also unpack the file and run it in one go (`--appimage-extract-and-run`), but people are not told so: it says that it deletes the folder in `/tmp` afterwards and does not, 43 MB for each version. The name of that folder is known beforehand, and a file that someone else on the computer has put there runs instead of ours. So the README has people unpack it in a folder of their own.
- **It does not open without FUSE**, and shows nothing on the screen then. The newest opener (type 2, up to October 2026) only unpacks the file when it is told to, and nothing in the file can tell it. So we would have to build our own: about 30 lines, but with them the sources of FUSE, squashfs and zstd, a container to build it in, and someone who keeps up with all of that. That is too much for what it helps. The usual desktops of Debian 12 and Ubuntu 22.04 bring the package `fuse3`, because their `xdg-desktop-portal` depends on it.
- **One copy at a time.** GTK registers the ID of the app on the bus of the session. A second start only tells the first one, which comes to the front. Without a bus nobody notices, so the folder with the settings is locked as well, and the second one says that it cannot start.
- **Closing the window** hides it at once. Flutter then asks the app, which tells the server where someone stopped and has 3 seconds for that. After 5 seconds the system ends the program (`alarm`): a timer of GTK would be stuck together with the app, because Flutter runs both on one thread. Someone who starts the app in the meantime would be sent to one that is about to go. That one starts itself anew.
- **It ends with `_exit`.** After an ordinary `exit` the graphics driver is taken down while Flutter still draws on another thread. That crashed about one time in twenty when the window was closed right after it opened. Taking the window apart first does not help, because Flutter lets go of its engine only when the program is idle.
- **The screen stays on** through the `idle-inhibit` protocol of Wayland. On X11, and on desktops that do not know it, `org.freedesktop.ScreenSaver` on the bus is asked. What GTK offers for this asks the session manager only, which Sway does not have.
- **The place of the window** is known on X11 only. Wayland tells no window where it is, so there only its size is kept. Full screen is kept on both, and on Wayland the desktop chooses the screen for it. The runner notes what the app asked for last: a video that ends with the window asks to leave full screen when the window is already gone, and no desktop answers that.
- **Settings** are in `$XDG_DATA_HOME/<ID of the app>`, and pictures in `$XDG_CACHE_HOME/<ID of the app>`. Both folders are closed to other people on the computer, because the settings hold the sign-ins. The development version has an ID of its own, so it never touches those of the real one.
- **Without a graphics driver** the app says so in a window, and in the terminal. Flutter would end the app without a word. The driver brings `libEGL`, but Debian and Ubuntu leave out `libGLESv2`, which Flutter needs as well. So there is one of ours in `lib/stand-ins`, made by `tool/toolchain/player.sh`: it has the driver find each function by its name. A copy of the real one ended the app wherever the rest of the system came from another version of it (libglvnd).
- **Where the processor draws**, for lack of a chip that the driver knows, Flutter's older renderer does it (Skia). With Impeller the large picture on the first page was cut off there, on every system tried. The first page came after 0.9 to 1.7 seconds with the older one, and after 3 to 9 with Impeller, on a PC that was busy with other work.
- **Pages open in the browser** through GTK. It is asked without naming our window: with one it says yes before it has looked whether there is a browser.
- **Servers at home are asked for in two ways** (`LinuxDiscovery`): one question to everybody at once, as on most systems, and one to each neighbour by itself. A firewall such as `ufw` drops what comes back from the first, because it comes from somebody whom nobody asked by name. So 48 neighbours are asked every quarter of a second, the nearest addresses first, and then all of them once more. Tried in closed networks with the rules of `ufw`: a server was there after 2 to 9 ms, and after 1.3 seconds at the last of 254 addresses. Without a firewall it takes about 1 ms, as before. A search takes 6 seconds, no longer than elsewhere, and in an empty home sends 32 KB.
  - **Who is a neighbour** (`findNeighbours`) is not said by the name of a card, of which Linux has many. Only a private network counts through which this computer reaches everything else, and only where cards look for each other. So Docker, virtual machines, tunnels and most modems are left out, and a bridge that someone made for the whole house is not. In a network with more than 1024 addresses it is the nearest ones.
  - **Each question leaves through the card that leads to that neighbour** (`IP_UNICAST_IF`), or not at all. Left to itself the system takes the way that it likes best. A VPN for work that uses the same addresses as the home, or one that takes everything, would get all 254 questions, twice in each search. A server at home may be listed then although nobody can open it before the VPN lets the computer reach its home. Tying the whole socket to a card (`SO_BINDTODEVICE`) would leave out a server on this computer, and older kernels only allow it to an administrator. Of two cards in the same network the better one counts, because `ufw` drops what comes in through the other.
  - **One who may not be asked** ends the socket in Dart, and with it the answers of the 47 others. A single rule against one device does that. So the others are asked again with a new socket, at once.
  - **Not all at once**, because the kernel notes everyone it looks for, for 3 seconds when nobody is there. That list has [1024 places](https://docs.kernel.org/networking/ip-sysctl.html) for everything the computer does.
  - **Windows needs none of this.** Its own firewall [lets such answers in for three seconds](https://learn.microsoft.com/en-us/windows/win32/api/netfw/nf-netfw-inetfwpolicy2-get_unicastresponsestomulticastbroadcastdisabled), and the app listens for two. What it needs is [another matter](#windows-specifics).
  - A development version only asks everybody at once, and leaves the neighbours alone.

### Android TV specifics

The host is a small program in Kotlin (`apps/client/android`) with one page that Flutter fills. It answers what Dart cannot find out or do by itself. What plays is a part of its own, see below, and so is what installs new versions, see [there](#new-versions). The same file runs on [phones and tablets](#android-on-phones-and-tablets).

- **Flutter lies see-through above the place where the video will be**, the same "hole" as on the Samsung. It can be a surface of its own, which the chip for the screen puts together with the video, or a texture in the window, which takes one layer less. `FLUTTER_IS` in `MainActivity.kt` is the switch. In the emulator neither was quicker, so a real device has to decide. A build for development takes either from whoever starts it, and with or without Impeller, for `tool/device/measure_android.py`.
- **Android repeats a held key every 50 ms.** Everything that goes by how long a key is held was made for one every 100, so the host lets every other one through.
- **Back belongs to the app on a TV.** Since Android 13 the system may take Back for itself and leave the app without asking it. Then it could not close a menu or its screensaver, so the host always says there that the app wants it.
- **Leaving puts the app away and does not end it**, as Android itself does since version 12. So coming back is not a new start.
- **What was on is there again, whatever became of the app.** The player goes back to the device as soon as nobody sees the app, and is opened again, paused, for whoever returns. Android ends apps out of sight when it needs their memory. It starts them with a saved state then, and without one after somebody closed them, so the host passes that on (`isComingBack`). What was on is kept in the settings, for one person at a time (`Comeback`). Devices that do not say whether somebody comes back are left as they were: a Samsung TV shows black until Play is pressed.
- **The sound is asked for around the player** (`ClaimingPlayer`, `Sound.kt`), whichever player that is. So the player itself leaves audio focus alone. The claim is given back with every pause, except while the app waits for the end of a call. From Android 8 on the system turns an app down by itself while another talks over it, and nobody is told.
- **Only headphones that go away pause.** Android sends the same message (`ACTION_AUDIO_BECOMING_NOISY`) when HDMI does, and a box may lose that for a moment when the TV changes its picture for a film.
- **The screen stays on during music and slideshows as well** (`screensaverHidesApp`). Android's screensaver is a page of its own in front of the app, which then counts as left. Tried: the music stopped. So for whoever has turned our own screensaver off, what plays still becomes small and moves after five minutes (MUS-5), on every page.
- **What plays is shown through Android's own `MediaSession`** (`Controls.kt`), not through that of Media3, which stands for a Media3 player while ours can be anything. The page in front gets the keys of a remote first and uses them all while something plays, so none counts twice (tried). The session goes with what plays, and no receiver for media buttons is named, so nothing can be started from outside after that. Alexa reaches it only in an app that names [a permission of Amazon's](https://developer.amazon.com/docs/fire-tv/mediasession-api-integration). Nobody is asked about that one, and devices without Alexa do not know it and take no notice (tried).
- **How large things are does not depend on Android.** The canvas goes by the shape of the screen alone (`TvCanvas`), so neither the density nor the size of text that is set in the device gets through to it. An app is not told what a TV cuts off at the edges. The pages leave 4.4 % free at the sides, and boxes with a setting for it (`wm overscan` until Android 9) give the app a smaller window, in which all of it is still there.
- **There is one page and nothing starts it anew.** Android would otherwise throw it away when the resolution, the language or a keyboard changes, in the middle of a film.
- **Settings are in the folder for files that are not copied** (`noBackupFilesDir`), because they hold the sign-ins. The manifest also forbids both the copy in the cloud and the move to a new device, which newer versions ask about separately. Pictures are where Android may clear up.
- **The search for servers needs no permission.** Android holds back what is sent to everybody at once unless an app has a lock for it, but servers answer only whoever asked. From Android 17 on an app has to ask before it may look around at home, and that goes for apps made for 17. This one is made for 16.
- **One file for 32 and 64 bits**, 37 MB. Each half alone would be about 18, but hardly anybody knows which one their TV needs, and many TVs with a 64-bit chip run a 32-bit Android.
- **The package says what to compile first** (`baseline-prof.txt`). Android installs an app without compiling it, and does that later, while the device rests, with what has been used often enough by then. So each new version starts slowly again. With the list, all of the player is compiled the first time the device rests. Tried in emulators of Android 9 and 11: four fifths of the code, where it was nothing before. The library that hands the list to Android comes along with others, and this version of it knows Android up to 14. A small file beside the package (`.dm`) does the same while installing, also on 16, but only for an installer that brings it along.
- **It runs from Android 7.1 on.** Each version of the app counts higher than the last for Android as well: 1.2.3 is 10203.
- **It is built in a container** from exact versions of Flutter, Gradle, its plugins and Google's tools. What Gradle fetches for that, about 500 parts, is in `gradle/verification-metadata.xml` with checksums, and anything else stops the build.

### Android on phones and tablets

It is the same file as for TVs. The host finds out once, before Dart begins, what it runs on (`Kind.kt`) and says so to `main`. Without a touchscreen it is a TV, unless it is a computer. A box at a TV may name one among its features, so that shops hold back no apps from it. So the host goes by what is connected, which Android tells every app at its start. A tablet begins at 600 points for the shorter side, as for Android itself, and what folds is a phone. On a TV nothing of what follows is even made (`Hand.kt`).

- **There are two halves.** Whatever needs no page belongs to the process (`Program.kt`): the engine with the app in it, the players, the sound, the media session. A page (`MainActivity.kt`) borrows the engine and brings the window. So the app can go on without a page, and does not start anew with the next one. What something wants of the window is asked for in one place (`Front.kt`): the screen that stays on, a rate, a brightness. A page that comes later gets all of it as well.
- **Leaving.** On a TV the program ends together with its page, as it always did. On a phone it does so only when somebody has put the app away. When Android takes the page for want of room, the next one shows what the last one did.
- **What Android draws along the edges is above the app**, with light signs whatever the phone is set to, since the app is always dark. Flutter's layer lies above every shade that a window has for them, so whatever scrolls below the buttons is for the app to dim. The start screen of Android 12 and newer takes its colour from the theme and shows the icon, so it needs nothing.
- **Back goes to whoever can use it.** Flutter tells the host whether there is a page to go back to. If there is none, Android takes the pull itself and shows the home screen behind the app. When another app has opened this one, such as the one that installs files, Android asks the page to end there. It is only put away all the same, or the program would go with it. Below Android 13 every Back still comes to the app.
- **The screen of a phone is as quick as it can be**, because some makers give an app 60 pictures a second until it asks for more. While a video plays, the system knows its rate, and changes to it only where nobody sees that.
- **A video goes on in a small window** when somebody leaves the app, once the player has offered its picture (`SmallWindow.kt`). From Android 12 on the system does that by itself, and lets the window grow out of the place the picture has. Devices with little memory have no such window.
- **Brightness** is in steps that look alike: half as bright for the eye is a quarter of the light. It goes with the window. Android gives the whole screen the light of any window that can be seen, also of a small one in front of other apps, so there the window asks for none until the app fills the screen again. Beside another app both have it, because the screen has only one. Where the device has sound that no app may change, the volume is not offered.
- **From Android 16 on nothing turns an app on a large screen**, and in a window no version does. `ScreenCare.canTurn` says so before a page offers it.
- **The network** is the one that Android has chosen for everybody, a VPN included. What counts as costly is what Android calls metered. A few devices refuse the answer by a fault of their own. There it counts as one that costs nothing.

### Music out of sight on Android

A phone ends an app that nobody looks at, unless a service of it stands in front with a notice. Media3 brings such a service together with everything that shows and steers music, from the lock screen to a car, but wants a player to talk to. Ours is one that plays nothing (`StandIn.kt`): it shows what Dart says, and hands on what is pressed. So there is no second queue, and no second place where it is decided what comes next.

- **`Outside.kt` holds the ends together**, one for the whole process. Dart tells it the same as the session of a TV (`client/controls`). It keeps the service (`PlayService.kt`) for as long as there is something to show, and the locks for the processor and the Wi-Fi exactly for as long as music plays or waits for the server (`awaitsServer`) or for the end of a call (`awaitsSound`). A press on play takes them as well, because Android keeps a phone awake for the key alone, and Dart may have to begin first. A car may hold the service longer.
- **What both sides know they forget together.** Dart tells of a title and a queue only once, because there is much in them. So when Android has the app put away while a car keeps the program, Dart lets go of everything too (`rest`), and tells all of it anew when somebody presses play.
- **A button is answered by Dart.** Until then Android shows what was asked for, and after two seconds what is.
- **Nothing starts Dart but somebody who wants to hear something.** After a restart Android asks for what was heard last, only to show it. That comes from a small file with the name and the picture, which Dart writes whenever it changes (`SystemPlayer.remember`). A press on play begins the program without a page and asks Dart to go on (`goOn`), which finds the queue in `MediaMemory`.
- **From Android 12 on an app out of sight may bring a service to the front only for something like a pressed key**, and from 15 on it gets the sound only once the service is there. So what somebody asks for waits until the notice is up, for half a second at most.
- **The program ends once nobody has any use for it**: the app was swiped away, nothing plays, and no car looks. Before that Dart tells the server where someone stopped (`rest`). Android itself would leave it lying about, with its line to the server open.
- **A pause is not waited out forever.** `SessionKeeper` lets go of player and server after ten minutes, only where there is a way back in from outside. A call does not count, because only an open player hears that it is over. Media3 takes the service from the front ten minutes after any pause, and at most that can be set, so `PlayService` asks for it to stay as long as the sound is only lent.
- **Who may come in is decided at the door** (`mayComeIn`). A service that a car can find can be found by every app, and without a check any of them could read what someone hears and look through their library. Keys count only when Android has sent them, or our own notice: they carry a word that each phone makes up once. It is kept, because until Android 11 a key for an app that was killed comes with the word that this one had. Whoever starts the service all the same gets nothing. It only stands in front for a moment then, since Android ends an app whose service does not.
- **On a TV the service is not there at all.** Android asks every app that has one what it could go on with, also on a TV. So the manifest has both parts switched off, and the program switches them on where it finds that it is on a phone. Android remembers that.
- **A film has no notice.** It stops when nobody sees it, and its small window has the buttons of the session. Dart says while there is one (`SystemPlayer.noteVideo`), so that a key of headphones begins no music in its place.
- **A device that was chosen is shown like music** (`MediaControls.showsOthers`, `OtherControls`), and also when it plays a film: there is no picture here that somebody would have to look at. Android calls that a player elsewhere, and then its keys for loudness, its slider and its lock screen are for that device by themselves. The service is what holds the line to it (`SessionKeeper._other`). A page that is hidden without one has its line cut, because it would only seem to be there.
  - The processor is kept awake for that, and the Wi-Fi is not. A pocket remote that says something now and then needs no quick line, and most phones hear a message to them while they save power.
  - What is on its way to a Chromecast counts from the moment somebody chose it (`RemoteDevices.coming`), also until something else that was chosen has begun there. The way takes up to 20 seconds, in which Android would put an app without a notice to sleep. A film that was on here stops meanwhile, like any other that nobody sees.
  - Nothing on there for 3 seconds is the end of it in sight, and only of a film out of sight (`remoteNextLimit`). An app out of sight may not put a notice back that it has taken away, so the last title stays until the next one has begun.
  - Only a chosen device is shown. Somebody whose TV plays while they read the news does not want its film on their lock screen, or their keys to be for it.
- **The queue goes over once**, with names, lengths and the names of pictures, and again only when it is another one. What is known about the title that plays, such as its picture, stands beside it. So Android compares 300 titles by identity when a song changes.

### Android Auto

Android Auto draws everything itself and asks the service of the music for lists (`Shelves.kt`). They come from `MediaTree`, through one more channel (`client/media_tree`, `SystemTreeHost`). `MediaTreeLink` puts it to work for whoever is here.

- **Whose music it is, is one line**: `_here` in `media_tree_link.dart`. It is whoever used the phone last, also while the app would ask for their PIN. Somebody who was never let in has no session at all until they were (`AccountStore.present`), so there is nothing of theirs for a car, a key or another device.
- **The way in is answered without Dart**, because Android holds a thread of ours until it is. Only a question for a list begins the program, without a page.
- **Bluetooth is sent away there.** It looks into every app with music as soon as the phone is on, and Dart would start each time for a list that hardly any car shows by Bluetooth. Its buttons and titles go another way and work.
- **A sentence is a line of the list.** An answer that failed is a message somewhere in one car and nothing at all in another. A line is there in all of them, and as a place that opens itself again it is also the way to try once more. That nobody is signed in is the one thing told as a failure: Android has a word for it, and the car shows the sentence over everything until a list comes.
- **What could not be played is said until it was heard** (`Telling.kt`). Media3 says it and takes it back in the same moment, and of two states that quick Android often passes on only the last, about one time in three on a busy device. So the app listens to its own session as a car does, and says it again until it has heard itself.
- **One class of Android's old library keeps its name** (`proguard-rules.pro`). A car sends it along when it looks for something. With a shorter name the search has no answer, not even a failure, and only in the finished package.
- **Pictures have an address of our own** (`content://`, `Pictures.kt`), since a car takes none from the network, and it would tell others where the server is. What stands in it is a name for a picture on the server and can be nothing else. It is no file and no path. Each comes from the cache of the app or from the server while the car waits at a pipe, so there is no second copy on the phone and no thread of ours stands still. It is given only to those who may also steer the music, and it never begins the program: whoever has a list has done that.
- **Android Auto is known by its name and by the key that Google signs it with.** Where it is not installed, any app could have its name. Most often Android trusts it anyway, because it reads the notices of the phone, but nobody has to allow it that.
- **What was chosen has its name at once.** Media3 wants to know what to play before Dart can say. So it gets the entry from the list as it was shown, and the queue takes its place when that is there. Of a list from before the program ended there is only the ID, and the name of the app stands there meanwhile.
- **The pictures and signs of our own places** are white drawings in the package, made from the same font as the icons of the app. Cars colour them.

### The screen of a car

A car with Android built in (Android Automotive) runs the app itself, as a tablet does. `CarWatch.kt` asks the car whether it is parked, and `ClientPlatform.car` says so in Dart: `unknown`, `parked` or `driving`. Anything but `parked` means no picture.

- **There are two locks, and each is enough.** Kotlin hears of it first and takes the picture away by itself: the view is gone at once (`Picture.isAllowed`), and no video decodes one (`Video.isUnseen`). Then Dart turns what plays into its sound (`QueuePlayer.hidePicture`), so the pages, the queue and the car's own buttons treat it as something to listen to. A theme video behind a page is stopped (`ThemePlayer`), and until there is a picture again a page has its theme song. It is the way of [What a car sees](#what-a-car-sees), so a film that is heard while driving is the same as one that was begun from a list.
- **The sound does not begin anew.** The player goes on and only stops decoding, so there is no gap, and the picture is back at once when the car only moved to another place. After ten seconds the sound alone is asked for while the first still plays (`Playback._dropPicture`), because half of a large film would be fetched for nobody. Where the server makes none, it stays as it was.
- **The car is asked, not its gear or its speed.** Google says so: what a screen may show can differ from one screen of a car to the next. The page asks once more when something covers it (`onCover`), because that can come before the news of why.
- **The app covers itself while the car drives** (`ParkedGate`). The car does so too, with a page of its own. But Google's car with Android 14 takes that away again when the app has played before and does not now: it remembers a player that is gone, opens its page with the buttons for it, finds none and closes it. Then a driver would have all of our pages.
- **Something in front of the app is not enough to know.** A phone pauses a film that nobody sees, and so does this one when somebody goes to the map while parked. Only the car's word turns it into sound.
- **`android.car` is a part of the system**, not of the package (`useLibrary`, `<uses-library android:required="false">`). It is touched only where Android says that this is a car. Its parts are asked for by name (`getCarManager(String)`), because the way by class came with Android 14 only, and an older car ended the app at its start. Cars before Android 11 want to be asked in another way, that could not be tried. Of them nobody knows, so they have no pictures.
- **A film has a notice there**, unlike on a phone: the car looks for one to know that it has to show buttons for it.

What Google says about it contradicts itself, and changes. This is how it was on 25 December 2026:

| Page | Says | Here |
| --- | --- | --- |
| [Parked apps](https://developer.android.com/training/cars/parked) | Videos are for Android Automotive only, games for Android Auto as well | So it is |
| [Video apps](https://developer.android.com/training/cars/parked/video) | `appCategory="video"`. Sound may go on while driving where the car has `com.android.car.background_audio_while_driving`, and such an app names it as a feature that it can do without. "Coming to Android Auto in beta". Publishing either is for partners only | Both in the manifest. The library it names for asking (`androidx.car.app`) is not needed |
| [Android Auto](https://developer.android.com/training/cars/parked/auto) | `CAR_LAUNCHER` on the activity from Android 15 on. "Games are the only parked app category supported" | Only in a file that people make and install by hand, see [below](#the-screen-of-a-car-from-a-phone) |
| [Help for drivers](https://support.google.com/androidauto/answer/19093605) | Videos in Android Auto with Android 17, in some cars of eight makers, for now with YouTube | The same |
| [Android Automotive](https://developer.android.com/training/cars/parked/automotive-os) | The page is paused at the least when the car drives off. Ask `CarUxRestrictionsManager`, never the gear or the speed. No `distractionOptimized` | So it is |
| [Compatibility mode](https://developer.android.com/training/cars/platforms/automotive-os/compatibility-mode) | Naming `android.hardware.type.automotive` switches it off: the car then adds no button to go back and no border | Named. Every page has its own arrow |
| [Quality of apps in cars](https://developer.android.com/docs/quality-guidelines/car-app-quality) | DD-2: the sound has to stop where a car does not have that feature | It goes on, because the app plays music as well and has its buttons on the wheel. For Google's store that would have to change |
| [Media apps in Android Automotive](https://developer.android.com/training/cars/media/automotive-os) | One package cannot be both a page for phones and a source for the car's own player | Tried: the car's player shows our lists and plays from them, but does not name the app by itself. That would take a package of its own |
| [Google's instructions for agents](https://github.com/android/skills/tree/main/cars/android-for-cars-parked-apps) | No `uses name="video"` for the lists of Android Auto beside the category | There is none, only `media` |

### The screen of a car, from a phone

Android Auto can show an app of the phone on the car's screen. The phone runs it, and the car is a second display of the phone. `CarScreen.kt` knows whether the app is on one, and `CarState` has three more words for it: `away`, `moving` and `still`.

- **What it takes to be offered there** is a door with `CAR_LAUNCHER`, and an app that calls itself a game (`appCategory="game"`). Google says so for its store, and [a tool](https://github.com/malebuffy/AndroidAutoMaker) that does just that to other people's apps works for its users, on [Android 17 with Android Auto 17.9](https://github.com/malebuffy/AndroidAutoMaker/issues/5) as well. We are no game, so neither is in the file that everybody gets. `CAR_SCREEN=yes tool/build_android.sh` adds both, from a manifest of its own (`src/carScreen`). The door has a name of its own, because the lists of Android Auto have the name of the app.
- **One page moves over.** `MainActivity` is there only once (`singleTask`), so Android takes it to the other display as it is, and nothing is left on the phone. When the display goes, Android ends the page if the display was private and moves it back to the phone if not. Both leave the program, the film and the queue as they are (`CarNews.takesPage`). Which of the two Android Auto does, only a car shows.
- **A screen that ends is not a car that is gone.** Android Auto can take its screen away because the car drives off, and by that the page can land on the phone in its holder. So `CarStay.kt` tells three things apart. Somebody opened the app on the phone (`away`): all is as ever. Only the screen has ended: the sound goes on, without a picture until somebody asks for it. Android Auto says that there is no car any more (`gone`): what has a picture, or had one, is paused.
- **The phone is never told whether the car is parked.** [Google says](https://android-developers.googleblog.com/2026/09/bring-android-game-to-car-screen.html) that Android Auto blocks such apps while the car drives. The [state of the connection](https://developer.android.com/training/cars/parked/auto) says that there is a car and no more. The speed is there for apps made of Google's templates only, and only with a permission.
- **So there are two locks, and each is enough.** The first is Android Auto: as soon as anything lies in front of the page, or its display goes dark, Android pauses it, and there is no picture. That says nothing of why, so the sound goes on for a look at the map as well. The second is the phone itself (`Stillness.kt`): it has to lie still. If Android Auto only drew something over the picture that it sends, the page would hear nothing, and then the second lock is the one that holds.
- **How the phone knows that it lies still.** Its accelerometer needs no permission up to 200 values a second, 50 are enough. All of 0.2 s is put together, which levels out an engine and leaves the road. Still is when 8 s of that stay within 0.08 m/s² of their middle. It has set off when the pushes add up to 0.4 m/s, because no car gets anywhere without pushing what is in it, and when it is shaken for more than half of 3 s.
- **How good that is,** with recordings that others have made of phones in cars: in [26 hours faster than a walk](https://github.com/onyekpeu/IO-VNBD), with the speed of the car beside it, it never took the phone for still. With 5 s and 0.1 m/s² it did so for 10 s, on a smooth road at 55 km/h. Of ten times that a car [set off](https://github.com/jair-jr/driverBehaviorDataset) it noticed nine within 0.6 to 2.4 s and one after 8 s, at 1 to 3 km/h each time. The numbers were chosen with the same recordings, so another road can be smoother.
- **What it cannot see:** a car that waits at a light, which is still for 10 to 30 s in these recordings. That is why the picture only comes by itself where the phone has been still since the app came there (`CarStay.kt`). Once it has moved, or something has covered the page and nobody knows what the car did meanwhile, somebody has to ask for it (`Session.askForPicture`). Until then both locks stay shut, so that whatever begins a video has none, also what does not come from the queue. What is left is an app that somebody opens on the car's screen at a light: there only Android Auto keeps the picture away. Nor can it tell a hand from a car, so a phone in a hand or in a pocket gives no picture. The speed from GPS could, but it takes a permission, sees nothing in a garage, and is no better at a light.
- **No other app opens from there** (`AndroidPlatform.otherApps`, `Device.kt`). Android shows it on the screen of the page that asks for it, so a trailer on YouTube would play on that of the car. YouTube knows nothing of the phone's stillness, and our own page is covered by then and hears no more of it. A car with Android built in hides other apps itself, but has the same rule, so that there is one.
- **The sensor of the phone has to be asked for.** For Android the screen of a car can be a device of its own, with sensors of its own, and once an app is on one, its context stands for that (`updateDeviceIdForNonUIContexts` in Android's `ActivityThread`). `createDeviceContext` gets the phone back. When nothing comes from the sensor for a second, nobody knows, and there is no picture.
- **Any other display counts as that of a car** until Android Auto has said that it has none. It is only asked there, on a thread of its own, and only a clear "not connected" counts. One answer is not enough, because it can be older than the display, such as when a car without a cable is back. So it is asked again whenever the page comes to the front and when the display goes, and Android Auto sends a word to everyone when its answer changes (`CarConnection.kt`).
- **Nothing on a phone without a car:** one look at the number of the display when the page is shown. The sensor and the listeners for displays and for Android Auto are only on while the app is on the screen of a car, the sensor only while somebody sees it.

### Mac specifics

The window, the menus and whatever else Dart cannot do by itself are in a small program in Swift (`apps/client/macos/Runner`). It has a class for each, and no files of Interface Builder.

- **It is built on a Mac**, with `tool/build_macos.sh`, for Apple silicon only: Intel would double the size for Macs that get no new macOS. macOS 12 is the oldest that Flutter runs on. `tool/check.sh` runs on Linux, so it covers the Dart side only. The tests of the clock, the lock and the kept files find out which system they are on, and run on a Mac as well: `flutter test test/{mac,clock,computer,platform}_test.dart` in `.toolchain/macos/apps/client`.
- **No package manager.** Flutter wants CocoaPods or a Swift package as soon as a plugin has code for the Mac. None has, and so it asks for neither. The project file is kept by hand: it takes whatever is in `Runner`, and all settings are in `App.xcconfig`.
- **The icon** is `AppIcon.icon`, the format with layers that macOS 26 wants. Icons of the old kind get a grey frame there. Xcode makes the pictures for older systems from it. Where it comes from and what somebody can choose is said [above](#the-icon-of-the-app).
- **Signed without a certificate** (ad hoc), because a real one costs money every year. macOS then warns about a download once, and each version is another app to it: it asks again whether it may look around at home. That is also why sign-ins are not in the keychain, which would ask for the password of the Mac after every update. What the app sends before someone has answered can get lost, says [Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), so it asks for servers again and again until there is one. Development versions do not look for servers at all, so that nobody is asked for each build.
- **No sandbox.** It is for the App Store, and would put our own player and a second copy of the app in the way. The hardened runtime only means something together with a certificate, and refuses libraries that are signed ad hoc. What Xcode adds for its debugger, which lets other programs look into this one, is left out.
- **What is kept** is in `~/Library/Application Support/<ID of the app>`, the pictures in `~/Library/Caches/<ID of the app>`. Both are closed to others in the same way as on Linux. macOS keeps the place of the window itself.
- **What goes on while hidden changes.** Behind other windows everything does, and without a window only music. So the platform answers that each time it is asked (`whileHidden`). Flutter is told by macOS when nobody can see the app, and then stops drawing by itself. It does not hear that the window was closed while another one of the app is there, such as the one about it, nor when nobody could see it before. So closing the window counts by itself (`SightListener`).
- **Quitting.** macOS asks the app, which hides the window and then lets Dart tell the server where someone stopped. Flutter's own way answers "no" first and ends later, which stops a Mac from logging out. After 5 seconds the system ends the program (`alarm`). Someone who opens the app in that time gets a new one. `bridge.py leave` ends it the same way. Dart ends before mpv does, and mpv calling it after that was a crash in every third quit during a film. So mpv is told beforehand to keep quiet.
- **The window has the controller of Flutter as its own**, and the video is inside the view of that one, below the app. With another controller around both, macOS 26 left clicks at the view of Flutter: keys worked, and no button of the mouse did. `tool/test_mac_mouse.sh` clicks in the finished app as AppKit does it for a real mouse.
- **Full screen comes back** with the next start, because Apple [asks](https://developer.apple.com/design/human-interface-guidelines/launching) for the windows to be as people left them. The window opens as large as it was below the full screen, and goes to a space of its own once it has the keys. Opened behind other windows (`open -g`) it waits for that, because a space of its own would take the screen from whatever someone does. Closing the window gives up its space too, and macOS says so just as if someone had left full screen. So what is no longer in sight changes nothing, neither in the program around the app nor in `WindowFullScreen`. A film waits behind the closed window, but the full screen it began is taken back at once. For that it has to find it as it was. macOS could bring back windows by itself (`isRestorable`), but only for whoever has turned that on, and it knows nothing of a full screen that a video began.
- **Keys** go to the app first. What it has no use for goes on to the menus, so Cmd+, and Cmd+W only stand there. Only the app knows what can be chosen, so it says so whenever that changes (`AppMenus`, `lib/input/menus.dart`). The menus of Flutter were no help: there, what the system could grey out by itself, such as closing a window that is not there, never is.
- **Two copies** never run side by side. The second one brings the first to the front and ends.
- **Before the Mac sleeps** it waits for every program. The app takes 3 seconds of that at most to tell the server. What it does once the Mac is awake is what it would do without the sleep: without a window, only music goes on.
- **The clock** that goes on while a Mac sleeps has another number than on Linux (`CLOCK_MONOTONIC_RAW`).

**The picture of a video** is on a layer of its own (`CAMetalLayer`) below the app, which is see-through and leaves a hole for it (`VideoView.swift`, `VideoDrawer.m`). Both ways were built and compared: this one, and a texture of Flutter as on Linux.

- Only the layer can be brighter than the white of the app, and so show HDR. It also shows each picture for as long as the film wants it, whatever the app does meanwhile. With a texture, Flutter draws all of the app again for every picture of the film. With the layer it draws nothing while no control is moving. Both take about as much of the processor and of the graphics chip.
- The price is a part in Objective-C that draws on a thread of its own. The frame of the layer is worked out in the same way twice, in Dart for the hole (`picture_area.dart`) and in Swift for the layer (`PictureArea.swift`, the same one as on iPhone and iPad), so that both change in one go when someone drags the edge of the window. Both have to pass the same cases (`test/picture_areas.json`).
- mpv can only draw with OpenGL for others. It draws into memory that both OpenGL and Metal know (`IOSurface`), with 10 bits for each colour, and Metal copies that onto the layer. mpv's own output for the Mac draws with Vulkan and brings a window with it, which would be more to build and nothing to put below the app.
- **HDR** goes through mpv as it is (`target-trc=pq`). The layer says so, together with the brightest point of the film, and macOS fits it to what the screen can do at that moment. That changes with the brightness that someone sets and with the light in the room, and only macOS knows it. Some films name no such point. mpv then says 10,000 nits, which is all that PQ can hold, and macOS would show the whole film darker. So the layer names 1000 nits for them. HLG becomes PQ on the way. Where the screen is no brighter than white, mpv makes ordinary colours of it, as on Linux.
- What the screen can do is asked of the one that the window is on, and again when that changes. The film that plays then changes over too. mpv is told first and the layer after it, and only then the hole opens, so that no picture is seen in the wrong light.
- The screen needs more power while it is ready for HDR, so the layer asks for that only while such a film is there.
- **Each picture is planned for halfway between two beats of the screen.** Asked for at its exact time, it came one beat early or late now and then. Pictures are seen 20 ms after mpv's time for them, and the sound waits for that (`audio-delay`).
- Nothing is drawn while nobody can see the window. The sound goes on, and the picture is there at once when the window comes back.
- **What the graphics chip decodes is not asked**, and so the server hears of no limits. Of what matters, chips before the M3 only lack AV1, and there the processor takes over by itself. That of an M3 Pro is quick enough for 4K with 60 pictures a second. An M1 has four such cores that are about a quarter slower, which should do, but nobody has tried it. Where it does not, the server would be no help: it would have to decode the same, and encode it as well. The answer would not say how quick a chip is either. That of the M3 Pro is slower than its processor with AV1 that has film grain.
- **Dolby Digital is not passed on to a receiver.** mpv would have to take the output for itself, which silences every other program and changes how the output is set up. So mpv decodes it, and an output with more than two channels gets each of them. Only what Atmos adds to them is lost.

**The player is built on the Mac** too, by `tool/build_mac_player.sh`, from the same sources as for Linux. Of what that takes, Xcode has the compiler, and everything else is fetched and checked in the same way: a Mac has no meson, ninja or pkg-config. Every library finds the others beside itself and names no folder of the Mac that it was built on. FFmpeg gets OpenSSL here, because what macOS offers it knows no TLS 1.3. Whom to trust is still up to macOS: our change to FFmpeg asks it about every server, so a certificate that someone added to their Mac counts as well.

To watch it without getting in anyone's way, open the development version with `open -g`: it stays behind, and draws nothing where it is covered.

### iPhone and iPad specifics

What Dart cannot do by itself is in a small program in Swift (`apps/client/ios/Runner`), as on the Mac. It has no storyboard, no CocoaPods, no Swift packages and no plugins. It is built on a Mac with `tool/build_ios.sh`, and runs from iOS 15 on, the oldest that Flutter runs on.

- **The program in Dart is apart from the window** (`Program`). It has all that Dart asks before the first page: what device this is, its network, its screen. So iOS can start the app without a window, for a job (`Refresh`).
- **Our own controller holds that of Flutter** (`AppController`), which is see-through. Below it lies our colour, the same as on the launch screen, and the picture of a video on a layer of its own, for the reasons it has one on the Mac.
- **Without a signature.** The file is built with `--no-codesign`, because AltStore and SideStore sign it with the Apple ID of whoever installs it. Without that word Xcode wants an account and a certificate. So nothing may depend on what only a paid membership allows, such as asking everybody at home at once for servers.
- **What is kept** is not in the keychain, but in a folder that no backup takes along (`isExcludedFromBackup`). Moving straight from one device to the next may copy it all the same. So the folder has a random name, and only that is in the keychain, for this device alone (`ThisDeviceOnly`). A folder with any other name came from elsewhere and is thrown away (`Folders.swift`). `identifierForVendor` looks made for it, but Apple says that it may change for apps that are not from its store when they are installed again, and that happens every week here. Everybody would be signed out. The keychain can be read from when someone first unlocked the device, so music in the background does not depend on the lock.
- **Being ended by the system** and being closed by a person look the same to an app that starts. What tells them apart is a note that iOS asks for when the app goes out of sight (`stateRestorationActivity`). It throws the note away when someone closes the app with a finger. The note holds nothing: what was on is in our own store, as on Android.
- **The edges** come from Flutter (`MediaQuery`). `TvCanvas` turns them into the units of the page, so that zoom levels change nothing about them. `WithinEdges` keeps a page clear of them, and knows when something around it already has. `KeyboardRoom` moves the page up while the keyboard would hide the field, and only as far as it takes, so nothing is laid out anew.
- **The buttons of a window on an iPad** are in none of these edges. From iOS 26 on it can be asked how far something in a corner has to go aside or down (`cornerAdaptation`), and `AppController` makes a rectangle of the two. Before iOS 26 windows had no such buttons.
- **The sound** (`Sound.swift`) is asked for right before something plays, as a film or as music. That happens on a queue of its own, because it can take a while. The player knows nothing of it.
- **The network** is the way that iOS itself would take (`NWPathMonitor`, `WayOut.swift`). It costs something when iOS calls it expensive, as mobile data and the hotspot of a phone, or when its owner has it save data. For the name of a Wi-Fi an app needs a permission, so what tells two apart is what their routers are called. iOS keeps back by itself what it loads for us while the app sleeps, and has to be told the same for each file (`Titles.swift`).
- **Servers at home** are found by asking each address of the home network by itself (`NeighbourSearch`), because asking all at once takes a word from Apple that only paid memberships get. It asks 48 at a time with half a second for each, over a socket of its own for each: Dart closes a socket at the first address that nobody has. All 254 take 3 seconds, and it goes round twice. Only networks over Wi-Fi or a cable count, no tunnel and no phone company. A development build asks nobody but the device it runs on, so that no test ever goes through somebody's home.
- **Whether the app may look around at home** cannot be asked. The question comes with the first attempt, and that attempt fails like one in an empty network. Only a connection that waits is told why (`localNetworkDenied`). So when not one question went out, `HomeAccess` opens a connection to a neighbour, and the page tells someone who said no. While the question is still on the screen the app is not in front, which counts as no answer.
- **Out of sight** iOS stops the app about a second later, unless it plays music. That is too short for a last word to the server over a slow line, so the app asks for ten seconds (`SceneDelegate`). After that nothing runs. No timer and no connection has to be stopped for it, and no music means no sound that would keep the app awake. Whoever has titles on their way asks for the half minute that iOS gives (`Overtime`). When that is used up nobody may ask for more: iOS then ends the app five seconds later, though it could just as well have let it sleep. So the word "used up" counts until the app goes out of sight anew.
- **A server that waits** is told by a job of iOS (`BGAppRefreshTask`, `Refresh.swift`), as nothing else runs without the app. Asleep, the app gets the same word as on Android (`wakes`). Ended, it starts at an entry of its own (`workUnseen`), which opens the downloads and nothing else: no session, no page. That takes a second and a half, and goes when somebody opens a window. Half a minute may not do for a long list and a slow server. So the servers of all people are told at the same time and before anything is asked of them, and every five seconds the app writes down what they know by then. The next time goes on from there. The app says that nothing waits any more only once that is written down, because iOS may end it right after. The same start orders more when iOS has loaded all that it had. The name of the job is in `Info.plist`, and stays the same when somebody signs the app under another name.
- **The small window** is that of AVKit on the layer that the picture has anyway (`SmallWindow.swift`), so nothing is opened anew. It has the picture alone, and the page stays behind (`SmallWindow.takesApp`). Playing in there counts as being in sight (`SightListener`), or the app would pause it. AVKit asks nobody before it pauses the player, so `Video` tells the app what it did, by the way of the buttons on the lock screen. The window closes when its layer has no video. So between two episodes the last picture stands still, and the next one takes over both the player and the layer: a new layer never gets a picture out of sight. iOS may say that it comes and then that it fails: only once it is there has somebody got what they asked for.
- **The light of the screen** belongs to all apps, and iOS does not give it back. So the app puts it back whenever it goes out of sight, and when somebody has changed it meanwhile it leaves it like that (`Light`).
- **The camera** hands over its pictures as they are, to be drawn by Flutter and turned there, and finds the codes itself (`AVCaptureMetadataOutput`). Everything that it is asked is on a queue of its own, because it takes its time.
- **Larger texts** of the system arrive as `textScaler`, and `TvCanvas` turns them into the automatic zoom level. **Reduce Motion** arrives as `MediaQuery.reduceMotion`, and not as `disableAnimations`, which is what Android's setting becomes.
- **What is at hand** is told by the system for keyboards and mice (`GCKeyboard`, `GCMouse`), and again when they come and go. Touch is always there.
- **Text** has the menu of iOS itself, from iOS 16 on. Our own would make iOS ask before each paste whether it may.
- **It cannot end itself,** and there is no question before leaving.

**On a device of one's own** `tool/device/install_ios.sh` signs the file with the Apple Account in Xcode. It has Xcode build an empty app of the same name for that device, as if somebody pressed Run, and signs the real one with what came of that: certificate, profile and rights. So the file stays the one that everybody gets. The name of the app has the team at its end, because Apple gives each name to the first team that asks for it. Of the teams in Xcode it takes the free one that belongs to a person, and stops where there is none: nobody signs in the name of a company because they once worked with its code. `tool/device/install_ios_test.py` has all of Apple's tools pretended.

**Simulated devices** are driven by `tool/device/ios.sh`, over SSH and without a window on that Mac. Taking pictures and starting things is `simctl`. It has no fingers and no keys, so a small test of Xcode (`tool/device/ios_hands`) runs for as long as it is needed and takes orders through files. It also says what is on the screen, as VoiceOver would hear it. A simulator gives an unsigned app no keychain, so that build has the entitlements for it in a section of its own, where only simulators look.

### Windows specifics

The window is made by a small program in C++ (`apps/client/windows/runner`) with nothing but Windows' own libraries. Where one function of Windows is all it takes, as for the clock, Dart calls it directly.

- **It is built on Windows**, with `tool/build_windows.ps1`, or with `tool/build_windows.sh` from a Linux PC that reaches one with `ssh`. Microsoft's Build Tools have to be there. Flutter, git and the tool for the installer are fetched into one folder, by version and checksum, and nothing is written outside of it. `tool/check.sh` runs on Linux, so it covers the Dart side only. All tests of the client also run on Windows, with `flutter test` in `apps/client`, and leave out what only other systems have. Those in `test/windows_test.dart` run nowhere else, because they ask Windows itself.
- **Nothing to install beside it.** The runtime of Visual C++ is inside the program (`/MT`), and Flutter's library brings its own.
- **The older renderer of Flutter draws** (Skia). Impeller, which is the usual one on Windows since 3.50, makes everything it may ever need before the first picture. With it the first page came after 340 to 560 ms instead of 150 to 250, and nothing was quicker afterwards. Look again with every new Flutter, because the older one will go some day.
- **One copy at a time.** Whoever has the mutex with the ID of the app is the one. A second start hands over the right to come to the front, and ends after 60 ms. If the first one is about to go, the second waits for that and opens.
- **Closing the window** hides it at once, and then asks Dart in the way that Flutter does (`System.requestAppExit`). Flutter's own way closes without asking as soon as the program has another window, and graphics drivers make some. After 5 seconds a timer on a thread of its own ends the program, because the thread of the window would be stuck too.
- **Once Dart has answered, the program ends on the spot** (`TerminateProcess`), and Windows takes back what it had. To take Flutter down first is what its template does, but mpv has threads of its own that go on calling Dart, and one call after the end of Dart is a crash. On a Mac that was every third quit during a film.
- **Signing out and shutting down** end every program that has answered `WM_ENDSESSION`. So the answer waits until the server knows where someone stopped.
- **Before the PC sleeps** Windows waits 2 seconds for all programs together. The app takes 1.5 of them at most to tell the server, and closes its line to it. The PC can also wake up by itself at night. The line comes back only when someone is there (`PBT_APMRESUMESUSPEND`).
- **The picture of a film that waits** went away with its file before the sleep, on every computer. It is opened again, still paused, as soon as the server can be reached. What says so is a new line to it, also when the computer was awake again before the server had heard of its sleep. That is later than the app is in sight, because a PC looks for its network first.
- **Servers at home are asked for in every network** that the PC is in (`WindowsDiscovery`). A question to everybody leaves Windows through one card only, the one it likes best. With a VPN or virtual machines that can be another than the one to the home, and then no server was found. What is sent from an address of ours leaves through the card that has it, so there is one question from each. A server that hears two of them is listed once.
- **When the graphics driver starts anew, so does the app** (`graphics_watch.cc`, `next_copy.cc`). A driver does that when it is updated and when it crashes. Flutter connects to the graphics chip once and never looks whether that still works (read in its source). So the window stayed black, or showed its last page for good, while keys, clicks and sound went on. Nothing but another Flutter helps. Direct3D tells the runner, which tells the server as before a sleep, starts the next copy and ends. That one opens in the same place, and in front only if the window was. A film is there again, paused, just as on a phone that ended the app meanwhile. A page is not, and neither is a channel.
  - **It waits until the driver is back**, because the next copy would otherwise draw with the processor for as long as it runs: that is what Windows does while there is no driver. It also waits until the size of the screens has not changed for 2 seconds. Windows makes them smaller meanwhile and moves the window into that, and right after it puts it back. After a minute it no longer waits.
  - **Whatever comes while it waits counts.** Someone may have the window back meanwhile, or the PC may have woken up only now. Both have the film on again, and what was kept of it is forgotten. So the app is told once more right before the next copy starts, as before a sleep.
  - **Each copy stays for 10 seconds at least.** If it is the app that has the driver crash, there would otherwise be a new window every second.
  - **It may be the film that has the driver crash.** Once three copies in a row have lasted less than a minute, the next one opens without it. Each copy hands on how many there were (`next_copy.cc`). The server still knows the place.
  - The next copy may find the settings still taken for a moment, so every copy waits for them, for up to 5 seconds (`lockFolder`). It reads them only then, because the one before may still write.
- **A display that was off** shows what was drawn meanwhile only after another picture. So one is drawn when it goes on. Without that, the window stayed white.
- **Alt** belongs to the menu that a window of Windows has, and Flutter's part of the window asks for one. Without a menu that is a beep, or a key that goes missing. The runner lets only Alt with the space bar through.
- **Sizes** are up to the app on every screen (`PerMonitorV2`). The place of the window is kept in points of the screen, together with the scale of that, both from one start to the next and while the app fills the screen. When it is used again it is made to fit the screen that is there now. On the way to a screen of another scale Windows also wants another size for the window, so it is put there twice.
- **A video that ends** takes the window out of full screen, wherever that is by then. Windows would show it and bring it to the front for that. So one that was put away stays so, and one that is closing stays hidden.
- **Full screen comes back** with the next start, because Microsoft [asks](https://learn.microsoft.com/en-us/windows/win32/uxguide/win-window-mgt) for every window to be shown again in the state it was closed in. What is kept is what the app asked for last, and not how the window looks at the end: one that is closing has gone out of sight, so a video that ends then no longer changes it. The window has the size of the screen before Flutter draws the first picture, so nobody sees it grow. Whoever has the app start put away gets it put away, but as the window it was, over the whole screen or maximised. A plain one instead would also be what is kept for the next start.
- **Settings** are in `%LOCALAPPDATA%\<ID of the app>`, which does not go along to other computers of a company. Only the account itself and the system may open the folder, whatever goes for the folders around it. Windows lets everyone pass through a closed folder to a file that is open to them. So when the rights of the folder are not the ones the app gives it, those of all that is in there are set anew (0.3 seconds for 5,000 pictures). At any other start it only looks.
- **The settings are also sealed** with the data protection of Windows (DPAPI), because they hold the sign-ins. The rights of a folder count only while this Windows runs. The seal also holds on a disk that was taken out, in a backup, and for another administrator. It does not hold against a program that the same person starts. The price: when an administrator sets a new password for someone, Windows can no longer open it, and that person signs in again. The old file stays beside the new one, because Windows opens it again once the old password is back. Then it only has to get its name back. Where Windows seals nothing, the settings are kept as text, and the report says so. Pictures are not sealed.
- **No time zone of its own.** Windows has one for all programs, so nobody is asked for one.

**The picture of a video** is on a layer of its own below the app, as on a Mac, because a texture of Flutter never has HDR. Windows puts the two together (`Windows.UI.Composition`, `video_layer.cc`): black at the bottom, then what mpv draws, and the app on top, which leaves a hole. So a film and the menus above it are one window to whoever takes a picture of it.

- **mpv draws by itself**, with its own output for Direct3D 11, into a surface that belongs to no window (`d3d11-output-mode=composition`). HDR, bringing it down to an ordinary screen, and the time of each picture are up to mpv, and nothing is copied. A texture was not built to compare. mpv offers others only OpenGL, which Windows does not have in every driver, so it would go through a translation and a copy, for a picture without HDR.
- **mpv takes a small change of ours** (`windows_player_mpv.patch`). Without a window it does not know which screen it is on, and takes every one for HDR. Now `wid` names our window, and mpv follows the screen of that. It also says when it has another surface. For this reason the app takes only the player that comes with it.
- **Flutter has to be see-through, and has no switch for that on Windows.** Its surface belongs to a window, and Windows takes those for opaque. ANGLE, through which Flutter draws, can ask for the right kind, but Flutter does not let anyone tell it. So the runner answers that one request in the place of Windows (`see_through.cc`), only in our own program and for the window of Flutter, and only from the first video on. Until then it passes it on as it is, and only looks which connection to the graphics chip it comes from.
- **This is what to look at with every new Flutter.** It holds for as long as Flutter draws through ANGLE. With Impeller it may not, and then a video would only be heard. The alternatives are a texture, and with it no HDR, or a window with the menus above another one with the video. The two would have to be moved together, and a picture of one would lack the other.
- **A window that is put away** has no size, and then Flutter makes no such surface, nor does mpv start to draw. But a film can start there, from a phone or a group. So mpv gets a size of ours for as long as that takes, and the runner asks Flutter for its surface once the window is back.
- **While someone drags the edge of the window** the layer stretches what mpv has drawn. mpv hears of the new size once nothing has changed for a tenth of a second, and not of each one in between.
- **HDR goes out where Windows sends it to the screen that the window is on.** The runner asks Windows when the window comes to another one and when the screens change, and the app asks the server accordingly from then on. mpv follows on its own, also in the middle of a film. It aims at the light that the screen says it can give, and measures that of the film. So one that names no brightness should not get darker, as it did on a Mac. That was read in its source and not tried.
- **The graphics chip decodes** H.264, HEVC, AV1, VP9, MPEG-2 and VC-1 where it can (D3D11VA). For the others, and where it cannot, the processor does.
- **Which of them this one can decode is not asked**, though Windows would say so (`ID3D11VideoDevice`). The settings do not claim it. The server hears of no limits, so an old laptop gets a film in 4K and AV1 as it is, and leaves out pictures when its processor is too slow. The playback information says who decodes and how many pictures were left out, and "How it is played" has the server convert it. To ask would help such a PC. But one with an old graphics chip and a quick processor would lose the original for nothing, because the answer says nothing about how quick the processor is.
- **Windows itself encrypts** for the player (Schannel), and says whether a server is who it says it is. A certificate that someone added to Windows counts as well, for the pages of the app only from its next start on, because Dart reads the list once. FFmpeg would also have it ask whoever gave a certificate out whether they have taken it back. Those of a server at home often name nobody to ask, and Windows then refuses them, although the pages of the app load. So that is left out (`windows_player_ffmpeg.patch`), as in the rest of the app.
- **TLS 1.3 is missing there.** FFmpeg asks Windows in an older way that stops at 1.2, and Windows 10 has no more than that. A server that speaks nothing but 1.3 shows its pages and plays nothing. The player of the Mac has OpenSSL for that reason, which could do the same here.

**The player is loaded late.** Defender looks at every library of a program at every start: about 20 ms for each in a virtual PC, and up to a second for all eleven. The app only waited for that to know what mpv can play. Now it has that as a list (`ownAbilities`), which the tests hold against the real one, and loads mpv 2 seconds after the start or with the first video (`LatePlayer`).

**Sound** goes out through Windows' own mixer (WASAPI, shared), so that other programs are heard too. Passing on Dolby or DTS to a receiver would silence them, and leave the volume to the receiver. It is left out until someone has a receiver to try it with.

**The installer** is made with Inno Setup. Its licence allows this for a free app, and it can be unpacked into a folder without leaving anything elsewhere, which was checked. It asks for no rights, closes a copy that runs, replaces it and writes down what it did for removing it. The others were worse for this: NSIS leaves all of that to us, WiX wants a fee from whoever earns money with it, and needs .NET, Velopack needs .NET, and an MSIX package only installs once it is signed.

**The Microsoft Store** comes later. It wants an account with a proof of identity, the name reserved, an MSIX package with the identity that the Store gives out, and a server that its reviewers can sign in to. Microsoft signs what is in there, so no warning comes, and Smart App Control lets it through. Settings would then lie in the folder of the package, so whoever changes over signs in again, unless we do something about it.

### The player on a computer

Films, channels and music play through libmpv. What it does for Linux it can do for Windows and the Mac too, so `platform/shared/mpv` knows nothing of the system: it is told which library to load and where to draw (`MpvScreen`).

- **Nothing waits for it.** Loading and starting it happens on a thread of its own, and every question is one that mpv answers later. So a server that hangs never stops the interface, and closing a video takes effect at once.
- **There is one player for as long as the app runs.** Each video is a file it is told to play. What the app wants of it, such as the speed or the place to begin at, goes along with the file, so nothing of the last video is left. A film that is resumed is opened at its place and never shows its beginning.
- **It has nothing of its own.** No settings that someone made for their own mpv, no keys, no window, no scripts. Scripts would even end the app: Flutter's library takes over how Lua reports errors ([flutter/flutter#196402](https://github.com/flutter/flutter/issues/196402)).
- **On Linux the picture is a texture of Flutter**, which `video_texture.cc` fills on a thread of its own. mpv draws straight into the memory that Flutter shows, in the size it has on the screen, and nothing is copied. Drawing stops while nobody can see it, and the sound goes on.
- **The graphics chip decodes** where the driver of the system can (VA-API), and otherwise the processor does. It is the same chip that draws, so this works on Wayland and on X11.
- **Where the processor also draws**, mpv does it in its quickest way (`apply-profile fast`). In its usual one, a film in 1920 × 1080 left out 128 and 345 of about 550 pictures on four processors, and now it leaves out 0 to 2, for about half of the work. A smaller texture did not help.
- **HDR is made ordinary by mpv there**, because a texture has no more than ordinary colours. For real HDR the video has to be a surface below the app, as it is on a Mac and on Windows.
- **Dolby Vision without another picture inside goes to the server.** Drawn this way, mpv shows it in green and purple.
- What it can play is what this mpv was built with. It is asked, and nothing is assumed.
- **mpv reads the subtitles in the file and shows none** (`MpvSubtitles`). It says which lines it would show at this moment, in the form of ASS whatever the file has, and those go to the app with their times. Two can be on at once. To turn some on, mpv forgets what it has read ahead and reads the film again from the last whole picture, up to 12 seconds back. Meanwhile the picture stands still: for 0.2 to 1.9 seconds with a film of 80 Mbit/s from a server on the same PC, while that was very busy. So the server gets a second first (`stopsForSubtitles`). When it has them already, as after the first time, mpv is not told to read any, and otherwise those of the server take over once they are there. For pictures it says nothing, so those come from the server.
- **We build it ourselves**, because the mpv of most systems is under the GPL, and the app is not. `tool/build_player.sh` makes mpv, FFmpeg and what they need from sources that `tool/toolchain/player_sources.txt` names by version and checksum. A Mac has `tool/build_mac_player.sh` for that. The player for Windows is made on Linux, with a compiler for Windows in a container (`tool/build_player.sh windows`, about five minutes). Windows itself has what encrypts, and what draws and decodes with the graphics chip. A published one would have 126 MB in one library, and ours has 33 in ten. They are separate libraries beside the program, as the LGPL asks, and their licences are in the app. Nothing is in there that the app does not use: no encoders, no scripts, and only the kinds of files that a server is asked for.
- **It starts on any desktop that has GTK 3 and a graphics driver.** The libraries for sound and for decoding with the graphics chip belong to the system, and some have none. An empty one of ours then takes the place: there is no sound, or the processor decodes.
- **Where nothing can be heard it plays on in silence**, and `SoundOutput` looks for something to hear it with. On Windows and a Mac mpv notices that by itself. On Linux it does not when the sound service was missing at first, so the app looks for its door and for loudspeakers every two seconds, and only then. mpv is told to try again once something new is there, but not in the last five seconds of a file that has all come in: when it has read all of the sound by then, it waits for more and never ends. A channel never has more than the next few seconds, and there it does no harm. PulseAudio and PipeWire put an output that leads nowhere in the place of the last loudspeaker (`auto_null`), which counts as none.
- **Sound goes through PulseAudio or ALSA**, and PipeWire answers to the first. The mpv of a PC would also try OpenAL, which ended the whole app where there was no sound: it reports that with a C++ exception, and Flutter's library gets in the way of those.
- While the app is developed without that build, it plays with the mpv of the PC.
- What it says goes to our log, up to 30 lines for each video and without the keys in addresses.
- `tool/test_players.sh` has a real mpv play short videos and checks everything the rest of the app counts on. Any other player can go through the same (`test/players/player_promises.dart`). On Windows that is `flutter test --run-skipped test/players` in `apps/client`, with the videos in `TEST_VIDEOS`, `libmpv-2.dll` in `MPV_LIBRARY` and its folder in `PATH`.

### The player on Android TV

Films, channels and music play through Media3, Google's own player, with the decoders of the device (`Video.kt`). The picture is a surface of its own below the app (`Picture.kt`), because only that way HDR and 4K reach the screen as they are.

- **Every video has a player of its own, and all of them share one thread** that is not the one that draws. What the app asks of them is done there in order, so a video that opens waits for the last one to let go of its decoder, and the app waits for neither.
- **The app draws the subtitles**, so Media3 has no part that shows any and never chooses one. `InnerSubtitles.kt` listens to the part of Media3 that takes the file apart, and keeps what it says of subtitles instead of Media3. So turning some on changes nothing of what plays, several can be on at once, and what lies ahead in the buffer is there at once. It takes no more memory than before, when Media3 kept them for nobody.
- **A list that grows is asked for from 1 millisecond on.** Media3 takes 0 as "wherever is best", which is near the end.
- **A list says that it wants to be looked at more often than it does** (`QuickLists.kt`). Media3 waits as long as the longest piece takes, and a channel that begins with one piece ran dry before it looked again. Long lists are left alone for longer, because reading one of an evening takes a while.
- **A list that has stopped growing is asked for again without end.** Media3 gives up after three and a half pieces. How long somebody has to wait is decided by the rest of the app, for every device alike.
- **What cannot be played counts as a failure.** Media3 plays a film without its sound, or the sound without a picture, and says nothing. So it is looked at which parts of a film have a decoder before it begins, and the server converts the rest. Some sound it does not even find, such as MP2 in an AVI or 24-bit PCM in a MOV, though it plays both from other files. So it is told whether the server has found any. There is no list of what Media3 reads in which kind of file: such a film takes one attempt more the first time, and is remembered.
- **A decoder that is taken says nothing about the file.** Another app may have it, or a film that is still closing. The server converts the film then as well, but only this time, while a file that the device does not know is remembered.
- **A video that begins right after another one waits for its decoder.** Some chips have not let go of the last one when they say so. That is [reported for one TV with a chip from Realtek](https://github.com/jellyfin/jellyfin-androidtv/issues/5908), where 4K in Dolby Vision fails after every "Next". Its log shows the chip refusing up to 6.4 seconds after it was given back, three times in a row with the same player, and playing with a new one after 8.4. What has failed is held as well, until Android takes it away after 3 seconds. So when Android says that a decoder is taken within 8 seconds after a video has let go of the chip, the same is tried again after 4 seconds, and once more after 6, each time with a new player (`DecoderWait.kt`). Media3 itself would go on to a decoder that is only a program when the chip refuses to open one, and a film in 4K is far too much for that. So as long as there is another try, no program takes over. And whatever the chip said, none does that Android does not say keeps up with this film (`keepsUp` in `DecoderSpeed.kt`): a Philips TV waited 14 seconds for Android's own decoder with a film in HDR10 and 4K that had been closed 5 seconds before. Then the server helps at once, and because the last film may have been the reason, the app does not remember that this one cannot be played. Only such a TV can show whether all of this is the cure.
- **A chip that fails in any other way right after another video is tried once more** before a program takes over or the server helps. The Philips TV did that once in about 130 openings. By what the app wrote down then, its chip had taken the film and showed nothing. In 387 further openings, some only 0.3 seconds after the last video, it never did, so nobody knows why. So any failure before the first picture counts: it refuses, it breaks off, it shows nothing for 6 seconds, or it does not even answer. Everything of the failed player is let go of, and a new one gets the same film at the same place.
  - *Only right after another video*, within the same 8 seconds, because nowhere else has a chip changed its mind. Elsewhere the file is the likelier reason, and another try only takes time.
  - *The wait is 1 second when the chip was let go of, and 4 when it was not.* The 4 and 6 seconds above are for a chip that says that it is taken. This one has said nothing of the kind, and whoever watches has waited already. Not at once, because it has just failed although it was free. A second is plenty where all is well: the Philips TV lets go within 0.2. Media3 gives up on a decoder that does not let go within half a second, and Android takes that away after 3 (3.3 for the newer kind). Until then every try would be in vain. The second try has 3 seconds to show a picture, not 6: the Philips TV needs half a second to one. To open has as long again for itself (`PictureWatch`), also in the first try and for each decoder after another one. Otherwise one that is there only after almost 3 seconds would be given up before it could show anything.
  - *Not for what is still being made*, so not for a channel. The app cannot remember of those what the chip does not play, so each change to such a channel would take longer.
  - *Not when it is of no use*: for a program, for a video that the chip does not claim to play (`Asked`), for a decoder that is known to be blind, after it was waited for as taken, and for a kind of video with which this chip has failed and shown none since (`Chip.isTrusted`), also when a program took over from it then. That it was taken does not count. So when the second try fails too, what the server makes of the film gets none of its own, and neither does the next episode in the same format. When the chip gives up in the middle, the app opens the film again at that place, and that was the second try.
  - *Neither outcome is remembered of the file.* Once the picture comes nothing has happened. When it does not, the film before may still have been the reason.
  - *A decoder that does not answer* holds Media3 up, which then does not say what has come in. So it is looked at whether one is still opening. Before, that took until the app gave up on the player after 30 seconds, also when no video was closed before.

  | The chip, right after another video | The server helped after | Now the picture is there after | Or the server helps after |
  | --- | --- | --- | --- |
  | says that it is taken | 12 to 14 s | 5 to 13 s | the same |
  | refuses, or breaks off | 1 s | 2 to 4 s | 2 to 5 s |
  | shows nothing | 7 s | 8 to 10 s | 13 s |
  | shows nothing, and does not let go | 7 s | 12 to 14 s | 17 s |
  | does not answer | 30 s | 12 to 14 s | 17 s |

  From the press on, reckoned from the waits for a film that is there at once and a decoder that opens at once or never. Tried in an emulator with Android 11, whose decoder speaks with Android as that of the Philips does (OMX): its process was ended or held while the film opened. There the picture came on the second try after 1.7 to 3.9 seconds when the chip refused, 8.5 when it showed nothing, 13.4 when it did not let go either, and 8.7 to 13.2 when it did not answer. When the second try failed too, the player gave up after 5.0 seconds, and after 15.5 to 16.6 when the chip never answered. No device has had to do it yet. The log has a line for each try with the reason ("Media3 got no picture, and tries again"), and the playback information says "picture on try 2" beside the decoder.
- **When no picture comes for 6 seconds although one should, the next decoder has its turn**, right after another video once the same one has failed twice, and after the last one the server. A TV from 2022 names a decoder for Dolby Vision in AV1 that takes everything, shows nothing and does not complain.
- **The second time a decoder gives up on the same film, the server converts it.** Some files kill the decoder of some chips again and again, as reported for [Fire TVs with one from MediaTek](https://github.com/androidx/media/issues/3648). Repackaged, the picture would freeze instead, because what the decoder trips over is still in there. Once can be an accident. For a channel it does not count, because what was wrong there has gone by. Android says which failures are the decoder's, and nobody else does, so on other systems nothing is different.
- **A jump stops one second before the end of a video that is still being made.** Beyond it Media3 waits for a piece that may never come.
- **It says no to a place beyond that end.** Media3 reads the list again every few seconds, and the app may know of more by then. It went to the end that it knew and was done, while the app showed the other place. Now the app asks again until it gets there (`GrowingSession`).
- **1 second has to be there to begin**, and 2 to go on after it ran dry. 50 seconds are fetched ahead, as far as memory allows: a 24th of the device's, at least 16 MB and at most 100.
- **Sound that a receiver decodes** goes there as it is, at normal speed and full volume. For anything else it has to be decoded here first, so the sound begins anew then. When only the receiver can decode it, the speed stays as it is.
- A decoder does not outlive the moment in which a receiver takes the sound again. Otherwise the receiver gets plain sound for the rest of the film after the screen has changed its rate ([androidx/media#2258](https://github.com/androidx/media/issues/2258)).
- **A receiver can be gone for a moment**, because the cable is dead while the screen changes its rate. A film whose sound only the receiver decodes waits for it then, up to 3 seconds after the screen is done. Media3 does not notice by itself that it is back before it has played any sound, so it is asked again four times a second. If it stays away the server converts the sound, but only this time: what is remembered as unplayable is about the file, and not about what is connected.
- The picture stays between two films in a row, and for one and a half seconds after the last one. A TV in HDR does not go black in between then, and from Android 12 on the screen keeps its rate only as long as there is a picture.
- **What the device can play is asked of the device** (`Abilities.kt`, `android_capabilities.dart`): its decoders with sizes, rates, profiles and levels, the kinds of HDR of the screen, and what a receiver takes. It says so again when any of it changes. Asking begins before Flutter does, so nobody waits for it.
  - Android gives the profiles of each codec numbers of their own, and the same number means something else for the next. So each codec has a table.
  - A decoder that is only a program counts as far as Android has measured that it keeps up, and up to the size of a DVD.
  - Nobody can ask Android whether a decoder makes whole pictures of a broadcast that comes in halves (1080i, 576i). So this is fixed: chips are taken to do it, which nobody has looked at yet on a TV of ours. Google's own programs do it [for MPEG-2](https://android.googlesource.com/platform/frameworks/av/+/refs/heads/pie-release/media/libstagefright/codecs/mpeg2dec/SoftMPEG2.cpp#313) and not for H.264, so the server does it for them there.
  - Sound that can be passed on counts as such only when something is connected that takes it. A TV also says so of its own loudspeakers; that it decodes, wherever that happens.
  - DTS goes to receivers only. TVs name a decoder for it that nobody has heard yet. HDMI counts as one, and an optical socket only when it names DTS itself, because a TV may list that socket with nothing plugged in.
  - One stick, the Fire TV Stick 4K Max of 2023, says that it passes DTS-HD on and is [silent then](https://github.com/NuvioMedia/NuvioTV/issues/2786). No app can notice that, so this one has its name in the code and gets the plain DTS that is inside (`SoundOutput.kt`).
  - Dolby Vision 5 needs both a decoder for it and a screen that shows it. Dolby Vision with a second layer (7) is never asked for: Media3 finds no decoder for it, and the server takes that layer out. Dolby Vision in AV1 is asked for only where HDR10 or HLG is inside as well.
  - A film with both Dolby Vision 8.1 and HDR10+ goes to the decoder for Dolby Vision like any other. Some devices, mostly with a chip from MediaTek, are said to [show it black or in magenta](https://github.com/androidx/media/issues/1895), and no app can notice, because the decoder does hand out pictures. The decoder for HEVC would avoid that. But then such films would be plain HDR10 on every screen that has Dolby Vision and no HDR10+, so it stays as it is until one of our devices shows the fault. Until then somebody who has it can choose a lower quality, and the server converts the film.
  - A file with Dolby Vision that the server has to pack anew, such as for its sound, comes without it, as HDR10 or HLG. In the pieces of a stream only the list says that it is in there, and nobody has seen yet whether a TV shows it then. Pieces of MP4 instead of TS would say so themselves. For that the app would have to choose the kind of piece for every video, and not once for the device.
  - A decoder for Dolby Vision that took a film and showed nothing is not used for that again, until the system of the device is updated. Right after another video that does not count, because then the last one may have been the reason. A decoder can have one name for every kind of video, so it stays in use for the others. Some chips call Dolby Vision something of their own (`video/dv_hevc`, `video/hevcdv`), so it goes by what Media3 asked for.
- **The screen shows as many pictures a second as the film has** (`ScreenRate.kt`), or a multiple of that, so that all of them stay equally long. How many there are says the server, because Media3 did not know it for our files. From Android 12 on the surface is told, and Android looks for the mode and does what the person has set ("Match content frame rate"). Before that Android has no such setting, only Fire TV has one of its own (["Match Original Frame Rate"](https://www.aftvnews.com/explanation-of-the-new-frame-rate-matching-feature-on-the-amazon-fire-tv/)), and the window asks for the mode. So the app has one too (`DevicePreferences.isScreenFollowing`), which counts on all versions, and is shown where the screen has another rate at the size it has now (`PlaybackCapabilities.hasScreenRates`). The player still hears how many pictures there are, because it waits longer for the next one of a slideshow (`choosePatienceMs`). Many TVs are black while they change, so the film waits: until 2 seconds after the change, or 1.5 seconds when none comes. Theme videos change nothing. Between two films in a row nothing changes, however long it takes: the player is told when nothing follows (`VideoPlayer.rest`), and only then does the screen go back.
- **The two permissions that Media3 brings along are left out**: it needs neither, and people would see them in the store.
- `tool/test_android_player.sh` has the real player keep the same promises as the one on a computer, on a device or in an emulator.

### The player on iPhone and iPad

Films, channels and music play through AVPlayer, Apple's own player (`Video.swift`). Its picture lies on a layer below the app (`PictureView.swift`), so HDR and Dolby Vision reach the screen as they are. The half in Dart is the one of Android (`SystemPlayer`), and both programs around the app answer the same questions.

- **The server repackages most films.** AVPlayer reads MP4 and MOV and nothing else. An MKV comes as a list of pieces in MP4 with the picture and the sound untouched, so it costs the server next to nothing.
- **AVPlayer gets the list of the film itself, not the one that names its versions** (`PlaybackCapabilities.opensPieceLists`). For a film in HDR the server names a second version there, converted to ordinary colours. On a screen without HDR AVPlayer takes that one, and the server converts a film in 4K that the device could play by itself. That took 20 seconds instead of one. The server has that list under one of two names. When it does not know how long a video is, as with one that a browser recorded or that was cut off, it lists the pieces as it makes them, as for a channel, and answers under the other name with an error.
- **It goes by the name of the app** (`videoAgent`). The server tells streams apart by who asks. Under Apple's own name it would make each of them twice, once for the player and once for our reading of the list.
- **It says little about failing**, so the app looks for itself.
  - AVPlayer plays the sound of a film whose picture it cannot decode, and the picture without the sound. So before a film begins it is looked at whether each of the two has a decoder. A DTS or MP3 track in an MP4 it does not even list, so it is told whether the server has found any sound.
  - H.264 with 10 bits or finer colours it claims to decode, and shows nothing. The app names only the kinds that work, and where no picture comes for 6 seconds although one should, the server converts the film. One should come once 2 seconds of a list or 20 of a file are there, or have been played since the last jump. A file may have to be read from far before the place where it begins, up to the last picture that is whole, and AVPlayer does not count that as loaded. Close to the end, where less than 20 seconds are left, it has all of those sooner than what comes before the place. So there one should come once nothing more arrives. The app keeps in mind which files a device refuses, so a slow line must not look like one of them. When neither that much nor a picture has come after 30 seconds, the app tries the next way and keeps nothing in mind. This is also how it ends for a heavy film that cannot be decoded: of one in 4K with 38 Mbit/s AVPlayer never gathered more than 11 seconds, and nothing it says tells such a film from a line that stands still.
  - When a file stops coming, AVPlayer asks for the rest once a second for ever. After 10 seconds without anything this is a failure. For pieces the rest of the app decides, because the server may have to make them first.
- **It is asked for the picture** (`preroll`), when it opens and after a jump while it rests. Left alone, AVPlayer on a real iPad first gathered 25 to 68 seconds of a film, mostly more than a minute, before it showed any of it. That took 0.6 to 2.8 seconds over a quick line and 10 over a slower one, and a good film was given up as one that cannot be decoded. Asked, it shows the first picture 0.3 to 0.5 seconds after it is ready. A simulated device gathers 7 to 10 seconds, or 3 to 6 when it is asked, so how long the wait is only a real one tells. After a jump AVPlayer now answers before the new picture is there. Over a line that is hardly quicker than the film, that can be seconds.
- **It begins where it is told to** without fetching the beginning, and every jump ends at the very picture that was asked for. The time line of the app waits until a finger rests before it jumps, so quick and rough jumps are not needed.
- **What is still being made** is played from the list of the server, which only grows. AVPlayer starts such a list near its end unless it is told a place before it has read anything. It begins with a single piece. When that runs out it would wait until it has several, 5 seconds or so, so the app has it go on as soon as there is anything. It needs no list of our own (`PlaylistRelay`), so nothing on the device has to be reached again after the app was asleep.
- **A place far beyond what AVPlayer's list has it gives up at once**, and says so only in the answer to the jump (`finished`). For one that is up to 8 seconds beyond, it waits. It reads that list every 4 seconds, also while it rests. When a recording that has been running for long is opened, the server hands over minutes of it between two looks, so "go to live" led nowhere. Now that is a no, and the app asks again until it gets there (`GrowingSession`). In films it never gave up on a jump, not even past the end or with a pause right after it.
- **Where the server needs 12 seconds or more for the second piece, AVPlayer counts from 4 seconds on instead of 0** once it goes on. From then on the clock is that far off, and a jump to the beginning may be refused. Nothing is done about that: a server that slow cannot keep up with the channel anyway.
- **Channels come in TS, and in MP4 when their picture is HEVC.** AVPlayer knows HEVC in MP4 only. The server looks for something in TS when it tunes in, whatever it is asked for, but takes the other kind of piece in the address.
- **An interlaced picture is converted by the server** (`VideoSupport.isInterlacedShown`). AVPlayer shows the lines of both halves at once, as combs. The server knows of most channels whether they are interlaced once it has tuned in, and makes 25 or 30 pictures a second of them.
- **One song goes over into the next without a gap** (`VideoPlayer.expect`). 15 seconds before the end of a song the app finds out where the next one is and names it. AVPlayer begins it by itself (`AVQueuePlayer`). By the time the app has heard that the first is over, reported it and opened the next, that one has been playing for a moment, and the app takes it over. When nobody opens it, it ends. One that is so short that it is over by then begins anew. Another volume only reaches a song that is named already, and never has it fetched again. When something else is to follow, the song is taken back before the app asks about the other one, and a pause before it is opened takes it back too. A song is not named while the server does not know how long the current one is, and is taken back once that has run 15 seconds longer than the server said: the address of the next one is only good for a while.
- **What the device can play is asked of the device** (`Abilities.swift`, `ios_capabilities.dart`).
  - AVPlayer says of a codec whether it knows it, and VideoToolbox whether there is a chip for it. HEVC and AV1 count when both say yes. Without a chip, a device of Apple is not fit for a film in them.
  - HDR10, HLG and Dolby Vision 8 are asked for in any case, because AVPlayer makes ordinary colours of them where the screen has no HDR. Dolby Vision 5 is only asked for when the screen shows Dolby Vision, because its colours are of a kind of their own. Dolby Vision with a second layer (7) is not asked for, and the server takes that layer out.
  - Dolby Digital Plus stays as it is, with Atmos in it. DTS, TrueHD, VC-1 and MPEG-2 are nothing to AVPlayer.
  - It is asked anew when another screen comes or goes.
- **The sound of the device** belongs to `Sound.swift`, as on Android to its audio focus. The player never touches it.
- **A build for development is mute**, on a device as in a simulator, so that nothing makes a sound for a test. That is decided in one place, in `Silence.swift`, when it is built: `tool/build_ios.sh` says `DEVELOPMENT` for whatever has a bridge, and looks into the app whether it is so. Films, music, theme songs and trailers all get their player in one place, `Video.swift`, and are mute from there on. Trailers on YouTube are not opened, because another app would play them, and no Chromecast at home is found. On a device it also shares the sound (`mixWithOthers`), so the music of another app goes on. The price: an app that shares gets no buttons on the lock screen, no calls and alarms are told to it as to others, and iOS may stop it sooner out of sight. All that has to do with sound is for the app that everybody gets.
- `tool/test_ios_player.sh` has the real player keep the same promises as the others, on a simulated iPhone. `tool/test_swift.sh` tests the rules in Swift that need nothing of Apple's: where the picture goes, and when one that does not come is given up. That runs on any computer with a Swift compiler, so `tool/check.sh` does it as well. On a Mac it also looks for a service that this Mac offers to nobody but itself.

### A video under a finger

- **The room below the picture decides** (`VideoStage`), and nothing else does: no kind of device, no way it is held. From 300 points on the controls stand there and stay. With less they lie over the picture and go. A window with a mouse keeps the bar of a TV: there a pointer that moves is enough to bring it back, so nothing has to stay.
- **The picture is placed once for each change.** The video is not drawn by the app but lies behind it, on a surface of the system. That cannot follow an animation picture by picture, so it never takes part in one. `buildVideo` stands wherever the picture belongs, and every platform puts its surface there.
- **One layer knows all gestures** (`VideoHand`). They share the finger: a tap may be the first of two, a pull may be for the line or for how loud it is, and a second finger ends all of that. Several detectors beside each other would settle this by who asks first. What starts at the edge of the system is not taken at all.
- **"Go to live" leaves after 8 seconds**, unlike "Next episode", because someone who went back on purpose watches a whole programme behind live. It comes with the controls from then on.
- **Subtitles shrink more slowly than the picture**, by its size to the power of 0.6. A picture across a phone is a third as wide as a page on a computer. As large as there the words would cover it, and a third as large nobody could read them.
- **What holds the device is given back by one thing** (`ScreenHold`): how it turns, its bars, its brightness. It lives as long as the page of the video.
- **The buttons in the middle keep clear of the white one also while there is none** (`HandControls`). It comes by itself, and if they moved out of its way only then, a finger on its way to "on" would start the next episode.
- **Full screen turns a phone until somebody holds it that way.** From then on Android turns it by itself again (`Turn.kt`), or the picture would stay on its side for someone who sits up.

### Live TV under a finger

- **One guide with other sizes** (`GuideForm`). Painter, rows and cursor are those of the TV. The form gives how wide half an hour and the channels are, and whether the number stands below the logo. A finger wants a name it can read in each box more than whole half hours at the edge, so there the time in view goes by the width.
- **A pull has one axis from its first 18 points on** (`GuideHand`). Channels and hours at once would lose both, and nobody pulls quite straight. A throw knows where it ends before it begins, a whole channel and a whole half hour, so what belongs there is asked for at once and not what flies past.
- **A sheet stands between a finger and a channel** (`ProgrammeSheet`), because each channel takes a tuner and may take it from somebody else. The logo and the list of channels go without one: nobody hits those by mistake.
- **The guide speaks through its painter** (`GuideVoice`). Its boxes are no widgets, so the painter says where each one is and what it says, for where the view comes to rest. Nothing of that is worked out unless a screen reader is on.
- **One dial, two faces.** `ChannelDial` has the rules, `NumberSheet` and the box in the corner show them. So a number means the same on a phone, on a keyboard and on a remote.
- **On a low page the tabs of a view and its tools share a line** (`ToolLine`), and the name of the place is not said above it, because it stands beside it. With three lines above it, the guide had two channels in sight, now it has five.
- **Running recordings are not cards on a small page.** There are two ways to watch one, and a card can be pressed for one thing only. Hiding the other behind holding would hide what people come for.

### A library in the hand

- **The letters are a strip, not 27 buttons** (`LetterRail`). A finger is told by its height alone, so a letter of 13 points is as good as one of 30. On a small page the strip takes 48 of the width and the cards give way for 40: a press on the edge of a card there goes to the letters, which are harder to hit.
- **A list goes where the finger rests** (`letterDelay`), a tenth of a second. Each letter costs a question for its place and one for what is there, and a finger that slides from A to T would ask forty.
- **Which letter is lit goes by the last title of the first row.** A letter begins somewhere in a row, and the first title there often still belongs to the one before.
- **The tools are the head of the grid** (`ItemGrid.head`). They go up with the cards, and the cards take their height into account wherever the list has to be put in a place.
- **The number in the filters is a question of its own** (`ChoiceCount`), and only where the sheet hides the list. Beside a menu at the side, the list says it.

### Choosing several titles

`ChosenTitles` holds what is chosen and `BatchEditor` does the same with all of it, both in `core`. The server has a request for one title at a time, so four are on their way at once and each can fail by itself: what is left stays chosen, and that is the whole report. A list hears of all of it in one go, or it would load again after every title.

Undo is made of what was known before. For a film that is in the list already. A series is marked by one request, after which nobody could say what of it had been watched, so its episodes are asked for first. An album in a playlist becomes its songs there, so what came in is what the playlist has now and had not before.

`Choosing` stands around a list and says what is at the foot. `LowerEdge` draws it there (`AtLowerEdge`), above the places and what plays, because a page itself goes out into the dark at that edge. `Choosing` is a frame and not a mode of `ItemGrid`, because songs are no grid. The menu of a title stays what holding a finger opens, with "Select several" in it: choosing at once by holding, as photo apps do, would have taken that menu away. The first page has all places in one route, and Back belongs to the route. So a page that has begun something says so to whoever shows it (`EndedByBack`, `PlaceBack`), and one that is not in front keeps nothing.

### Music under a finger

- **One page of what plays, three forms** (`PlayingForm`). The room decides, and only the frame differs (`ThumbPage`, or the two halves of a TV): the line, the buttons, the lyrics and the queue are the same parts everywhere. The cover is the one thing that can be of any size, so it gives way, and nothing on that page ever scrolls but the lyrics. Whether the quick things below have words is reckoned from the heights of all texts (`ButtonRow.measureTiles`) with the longest name a song can have, so they stay as they are from one song to the next.
- **What follows the clock is drawn again only when it says something else** (`ObserveWhat`). The position changes several times a second, the chapter of a book every half hour.
- **The queue hears of a song under a finger only when that lets go.** The list shows it in its new place at once, but each move would tell the player, the notice of the system, a car and a group.
- **A song that was taken out can come back only into the same queue** (`PlayQueue.takeOut`), and to its place in both orders, the shuffled one and the one without Shuffle.
- **The songs of an album are lines of its page** (`songSections`) and not a list inside it. A list in the middle of a page keeps every finger that lands on it, and what is below could only be reached beside it. A TV keeps the list: a remote moves through it, and nobody pulls.

### A phone as remote control

- **What plays elsewhere is not chosen** (`PlayingElsewhere` beside `RemoteDevices.current`). Both are a `RemotePlayer`, with the same page and the same strip. But a device that somebody chose gets everything they play from then on, and somebody who only pauses the TV from the sofa wants the next song on the phone.
- **The server tells, nobody asks.** It sends a list of sessions when something changes in one of them. One question comes first, because it does not send the list to begin with, and one after each new line. A line takes one such wish, so `SessionNews` shares it between the strip and whoever controls a device.
- **Only where somebody would see it:** a page with a strip at its lower edge, and an app in sight (`RemoteHost`). A TV asks for nothing. Out of sight a device that is controlled stays the same `RemotePlayer`, and only its line to the server rests (`RemoteDevices.hide`), whatever page is open.
- **It is one device for as long as that plays.** With two TVs on, a strip that changes with every message of the server could not be pressed.
- **The page never measures itself.** The arrows give way first, then words below signs, and then the line for the loudness, whose two steps fit into the corners of the arrows. What is left over goes to the picture, and all of it scrolls when even that is too little (`HandRemote`).
- **The keys at the side** come to the page before the system uses them, on devices that say so (`DeviceVolume.lendsKeys`), and it keeps them only while it is in front.
- **One text at a time is on its way** while someone types. Each says all that is in the field, so whatever comes in between can be left out, and none can overtake another.

### Photos and books under a finger

- **One place knows all the fingers** (`PageHand`), for photos, comics and text. A pull, a pinch and two taps want the same touch, so none of them can be a layer of its own. It holds the pages beside the one shown and moves them, and only the page that comes to rest is built anew.
- **Two fingers win at once**, also against a list, the edge that goes back and the pull that closes. One finger is for the pinch only while the picture is close, and otherwise free for whatever is around it.
- **How large a picture is shown is a number** (`PictureZoom.scale`) and no longer a step. A remote still goes in two steps, to the pixel where it went before.
- **The reading says what is beside a page** (`peek`), because it knows spreads, strips and chapters. Null with `hasMore` means that it is not ready, and then something empty is pulled in rather than nothing.
- **Days are lines, not lists** (`PhotoDays`). The server gives photos by the hundred and knows no days, so a line begins where the date changes, as far as the photos are known. Where nobody has been yet, there is no line yet either. That is why a jump to the end of 5,000 photos loads what lies between.
- **What is over a page belongs to the page** (`PassingArrow`): the arrow, the buttons and the bars of the system come and go together. `ScreenHold` keeps a list of whoever wants the bars away, because a video can lie over photos, and one book can follow another.

### Signing in with a finger

A page for a hand asks for one thing (`StepPage`): a title, what there is to choose or to type, and buttons over the whole line, in one column that scrolls as one. Choosing a server, its address, a password and every other line of text have that form (`form_screen.dart`). Everything about a server that somebody signs in to is in one place, for the page of a TV as well (`ServerDoor`): who is on it, their faces, the number, and why somebody was refused.

- **The page is there before the server has answered.** Somebody who comes back would wait for it otherwise, and it almost always answers. Whether it is still there, and who it knows, is looked up behind the page. Only an answer that changes something shows, and only a page that is in front asks something. The form belongs to a server and not to one of its addresses, so it keeps what was typed when the server answers elsewhere.
- **A page with lines ends above the keyboard** (`AboveKeyboard`) and scrolls, where every other page is pushed up as a whole (`KeyboardRoom`). So the button below the line is in sight as well, and nothing is out of reach.
- **The form says when it ends.** A password manager keeps what was typed if the form goes once somebody is let in, and forgets it if it goes in any other way. All pages go at once then, so the form looks that up as it goes (`SignIn.isIn`). On the page of one person there is no line for the name, so the form tells it who that is (`_KnownName`). Without that it would keep a password that belongs to nobody.

### Letting people in on another device

Quick Connect gives a device a number, and whoever is signed in elsewhere says that it is them (`POST /QuickConnect/Authorize`). A device can ask for several numbers at once, and each lets in one person, on 10.11 and 12 alike. An administrator may do it for others, everybody else gets 403. So it takes no plugin to sign in a household with one QR code.

- **The code is an address that any phone understands** (`DeviceRequest`): Jellyfin's own page with the first number. What the app needs in addition stands behind that, and all of it behind a `#`, which no browser sends to anybody. More numbers make a finer picture that is harder to read across a room. So there are six, written as one, and the picture has them as digits, which take a third of the room of letters (`QrCode`). Of the ID of the server eight characters are enough.
- **Nothing is sent to the address in the code.** Anybody can print one. The phone goes by the ID, looks for the server among those that somebody here is signed in to, and talks to it where it knows it to be.
- **The first number is used last.** The waiting device has no other way to know that everybody is in. Whoever types the number or uses the page of the server has that one too, and is in at once. The others are used in their order with none left out, because the device only asks about the first two that are free. Two phones that let somebody in within the same tenth of a second can both be told that they did, though only one of the two people is in: the server does not look again whether a number is taken. That is rare enough to live with, and the faces on the TV show who is in.
- **Our page on the web only stands between the camera of a phone and the app** (folder `site`). Android opens an address in an app without a question only when a page under that address names the key of the app (`assetlinks.json`), and nobody has a page like that on their own server. The server and the numbers stand behind its `#`, so the page never learns them. It has no way to find out whether the app is there, so whoever gets to see it does not have it, and goes on to the server.
- **The camera is that of the system** (`CodeReader.kt`, Camera2), and ZXing finds the code in its pictures. Google's own reader is closed and wants its services. ZXing gives up on a code that is seen from more than 45 degrees beside it, so two of three pictures are stretched before it looks, which takes it to 55. The camera is twice as close as usual, and goes by the light in the middle: around a TV it is often dark, and then the code would be nothing but white.

### Settings in the hand

- **A setting is a line that knows all about itself** (`SettingRow`): its name, what it is set to, and what a tap does. Each page is a list of them (`rowsIn`), apart from the page that shows it. So the search shows the very same lines, with nothing to keep in step: a setting that is added to a page is found, one that is hidden there is not, and a PIN is asked for in both places. They are only listed once somebody types.
- **What a list begins with is a part of it** (`ListHead`), for menus and settings as for rows with pictures. The field to search in is in there and not above it, so on a phone on its side it leaves the room to the list. While someone types, the list stays the same one with other lines, or the field in it would lose the keyboard.
- **Turning off "Always ask for my PIN" takes the PIN**, turning it on does not. Otherwise somebody who was handed the phone could make sure to get in later.

### Subtitles

Text subtitles are drawn by the app, and so are styled ones and the pictures of Blu-ray discs (PGS): burning into a 4K HDR film forces a full transcode, which most home servers cannot sustain. Pictures from DVDs and broadcasts are still burnt in.

They come out of the film itself where the player hands them out (`PlayerSession.readSubtitles`), which is on Android and, but for pictures, on a computer. `findInner` matches the tracks of the player with those of the server by their order, and leaves it to the server where kinds or languages do not fit.

- After a jump Media3 begins at a key frame, so a line that was already on screen before it may be missing. The next one is right.
- Styled ones begin with what the file has said so far, and those of the server take their place once it has all of them, because signs often stay for minutes and a jump would lose them. The fonts are handed over, and no picture in between is empty.
- A shift of the timing asks for lines that the player has not read or has read long ago, so then the server's take their place as well, whatever kind they are.

From the server PGS comes from `/Videos/{id}/{source}/Subtitles/{index}/Stream.pgssub` as the disc has it, which can be tens of megabytes for one film. Asked for as a file, it leaves direct play alone in 10.11 and in 12.4.

- The server digs all subtitles of a file out at once, before the first byte comes, and goes on when nobody waits for it any more. Asking again gets there.
- So asking for one of them early (`EarlySubtitles`) has all of them there later, also those of pictures. It reads the whole file once: 20 GB took 28 seconds of a fast disk on 12.4 and 16 seconds of the processor, and 60 MB stay on the server. A video that ran meanwhile, at 80 Mbit/s, was never held up. A larger file takes as much longer, and a disk of 150 MB a second needs 7 minutes for 60 GB. That is why it waits until the video runs well, and only for those who usually read subtitles or are about to.
- 12.4 answers with the part that was asked for. 10.11 always sends the whole file, which the app then keeps, up to 96 MB.
- The app reads on in pieces of 128 KB, 30 seconds ahead. A far jump looks for the place by halving the file, which took 9 requests and 1.3 MB in a file of 57 MB.
- Decoding a line takes a quarter of a millisecond on a PC and a full screen 5 to 8, so it stays on the main thread. On the TV this has not been measured yet.
- The segments that say which windows of the screen are in use are passed over. Other players do so too, and nothing in the files we have lies outside of them.

Styled subtitles (ASS, SSA) come from `/Videos/{id}/{source}/Subtitles/{index}/0/Stream.ass`, their fonts from the attachments of the video.

- Both have to be in the device profile as external, or the server draws them in: it turns them into nothing else by itself.
- 10.11 rewrites a file that is asked for in the other of the two formats, and only the words are left. The path of a file beside the video tells which one it is. 12.4 hands out the file as it is, or converts it with everything in it.
- The rules are in `core/src/playback/styled/`: `StyledFile` reads, `StyledLine` knows what a line looks like at any moment, `StyledSetter` breaks and stacks, `StyledStage` says what is on screen. Only measuring and drawing letters is left to the engine (`StyledSheet`, `StyledBrush`).
- How much is drawn is limited by counting it. While something moves, there are at most 30 pictures a second and fewer on a device that does not keep up, so that the video and the remote have their turn.
- On a PC a picture with dialogue, a sign and a song takes 0.5 ms to work out, and one with 200 new shapes 8 ms. On the TV this has not been measured yet.

### Chromecasts

`packages/cast` speaks with Chromecasts by itself, without Google's code. So nothing of Google's runs in the app, and the same line serves every platform. The page that plays on the TV is Jellyfin's, the one that the server names (`CastReceiverId`).

- **A line** (`CastLine`) is TLS on port 8009, with messages that have a length and seven fields. Google only describes what is said on it, so the numbers of the fields are from [Chromium](https://chromium.googlesource.com/openscreen/+/refs/heads/main/cast/common/channel/proto/cast_channel.proto).
- **Whatever happens to it ends the line and never the app**: a message that nobody can read or that is longer than 64 KB, a cut in the middle of writing, a device that says nothing for 10 to 15 seconds. We give a sign of life every 5 seconds. Every question has a limit.
- **Leaving is only a cut.** A goodbye to the page would end it, and what plays there is to play on.
- **A status without a list of pages** says nothing about them. Devices leave it out while a page is on its way.
- **The certificate of the line proves nothing**, because every device makes its own. `askForProof` asks for something signed over that certificate and a question of ours, and `checkProof` follows it to one of the two roots that Google has published. Whoever is neither `genuine` nor `outdated` gets nothing before the person has said so.
  - The rules are those of Open Screen, [Google's own code for casting](https://chromium.googlesource.com/openscreen/+/refs/heads/main/cast/common/certificate). The chains and signatures it is tested with come from there too ([third_party](../third_party/README.md)).
  - All of it is plain Dart, which has neither the fingerprints nor certificates without a package. What may be written in one way only is refused in any other. For a signature the whole of what has to come out is put together and compared, because those who only looked for the fingerprint in it have been deceived.
  - `outdated` is no `unknown`: in March 2025 the certificates of millions of real devices ran out, and since then Open Screen goes on for 15 years with those that were made to last for more than 5. So does the app, by the same dates.
  - Every other wrong date is `untimely`. Two of the published chains are from televisions whose certificate lasts for a year, and one that has run out says nothing about who has its key by now.
  - Not looked at: the list of certificates that Google has called back, since a device may leave it out and Open Screen goes on without it, and whether a certificate is only for sound. Keys that are not RSA and SHA-384 or SHA-512 are not known here, and no published chain has them. A device with one would be `unknown`.
  - Every single bit of three published chains was turned once, 53 672 times, and none was taken. A check takes about a millisecond on a PC, and 12 to 23 for the worst that a fake device can send: no two certificates are compared twice. A television with a Chromecast in it is `genuine` (24 December 2026). On a phone it has not been tried.
- **Where the server is** (`CastAddress`): a name with a certificate stays. Any other name goes out as numbers, because Chromecasts ask Google for names, which knows none of those at home. What means this computer itself becomes the address that this computer has towards the device.
  - Of several, such as those of Docker and of a tunnel, the system says which one leads there: `SystemWays` names the device for a socket, sends nothing, and reads where the system put its own end. Dart does not tell that end. Where the device is only known by an address of its own network (`fe80::`), the way out to the internet has to do.
  - No address goes out before the server with the right ID has answered at it. Where none answers, the name stays, because what stands before the server may listen to nothing else.
  - A server that answers only its own computer has no address for a device. That is known before anything starts on the TV.
- **For whom it plays** (`CastSignIn`): a device gets a token of its own, by Quick Connect, with the app standing for both sides. It is kept for each person on each phone, under a device ID made of both. So the server itself ends the last one when it makes the next, and nobody ends what somebody else plays.
  - It ends when the cast is ended here and when the person signs out, also one that is still being made then. While the server cannot be reached it is kept, and the next one ends it.
  - The server makes it at the moment it lets the device in, and ends the last one with that. When its answer is lost, there is one that nobody here knows. The app can ask for its token for 10 more minutes, and does so to end it.
  - Where the server makes none, the device gets that of the person, as in the official app: Quick Connect is off (401 when asking for a code), or they may not have another device or session (403 when letting it in). A 401 when letting it in means that their own sign-in has ended.
  - Whoever joins what plays already uses the token that is there. A new one would stop the film.

**Playing on one** is playing on another device. `CastLink` is a `RemoteLink` like the one to other Jellyfin apps, and makes of what the page and Google's player in it say what the server would say of an app (`SessionInfoDto`). So the wishes, the queue and the page with the buttons know no difference. Below it, `CastStage` has the line and the page on the device, and makes the line again when it is cut. `Casts` belongs to a person, has the one device in use, and keeps what was sent there, so that the app can go on with it after it was gone. `RemoteDevices.cast` chooses a device, and `casting` says how it goes and what went wrong.

- **One after the other:** the line, the proof, the address of the server, a token, the film. The page needs some seconds to come up and does so meanwhile. It learns nothing before there is a token for it.
- **What the page does wrong** was seen on a television with its version 1.3.2, and the pretended page in `packages/cast/test` does the same.
  - It misses what is said right after its start. So `PlayNow` is said again every 2 seconds until the page says anything at all, and at most 8 times. A page that has spoken is told only once more, after 8 seconds, because every `PlayNow` begins the film anew.
  - It has words for other tracks and other places in the queue, and sends the server numbers with them that this does not take. So everything begins once more, from the place where it was: stop, wait until that is over, play. The screen shows what was asked for from the first moment on. Only the next title and the one before go by a word of the page, which is quicker.
  - It lays "Ready to cast" over whatever is on when the server has answered its stop, if nothing follows in the queue, and takes that away only with the next film. So the next one is asked for when the server does not list the last any more, or after 3 seconds. A film that never came may not be on that list at all, so after one that the server converted it is always those 3 seconds, counted from its end. The server answers after 0.02 to 0.04 seconds, but after 1.7 to 2.1 when it converted the film, because it waits until that has ended. So the app ends that itself just before it says stop, and then the answer mostly comes as quickly. The last title of a queue begins anew for the same reason, also when it is the next one. `Identify` for a film that is on its way covers it too, so whoever comes back only says that when the film moves.
  - While a film loads it hears no stop. Its player ends nothing before the first of it is there, and a second film waits for that as well. So the app ends the page (0.1 seconds) and puts it there again for the next film (2.3). A stop then shows on the screen at once. It also keeps the place: a film that ends before it began would tell the server zero. Every film but the first on a page tells it that zero as soon as it loads, and then the server lists the title and keeps the zero. So once the page is gone, the app tells the server where the film was to begin. Only songs are left to the page, because they do not take long.
  - **The device refuses to begin with a page right after the end of the last one** (`LAUNCH_ERROR SYSTEM_ERROR`), a television each time within 0.2 seconds and never after 0.25. So it is asked again every 250 milliseconds, for 5 seconds at most, and nobody waits where nothing is refused. A stop or another device ends the asking (`CastStage.callOff`), and another film simply takes the place of the one that was to come. When all of it is refused, the news is `refused`, and the page about the device offers to try again and to go on here.
  - One in five of its stops never gets to the server, because the place in them is a number such as 3809467419.9999995 (400). At the end of a title it has forgotten which one that was, and the server does not take that either. Then the title would stay on for 5 to 10 minutes more, and the place would be that of some seconds before. The app hears the same words and tells the server itself, in the name of the page, but only while the server still lists the title for that device, and never when the page has already said a stop that the server takes. That stays on the list for two seconds when it was converted, and a second one would count twice.
  - It looks for the text that somebody chose, and when there is none, because they want none or pictures, it leaves on the last one. So the app switches the text off before it stops a film, as nobody may be connected any more when the next one comes. After a title that ended by itself it does that when the next one is there.
  - After a jump the player says `PLAYING` until the film goes on. Only its rate is 0 meanwhile, and that counts as standing still here. In 843 messages of a television that was never wrong.
  - It plays whatever it does not understand, so it is told nothing but what `CastCommand` lists.
  - It begins a title once for each time that it was told to, also when somebody wants something else by then. So the app counts what is still due (`_due`), and an end that only makes room for the next beginning is no failure.
- **Between two titles nothing is on for a moment.** When one is over by itself, the next one of the queue counts as asked for at once. So it shows, a stop or a jump in that moment is not lost, and the app says when the page does not get it. What comes after a single episode is known only to the page, and after somebody came back the app cannot tell apart two titles in the queue that are the same. Then it waits 3 seconds before it takes the end of one for the end of all.
- **Late is not the same as failed.** `waiting` comes 25 seconds after somebody asked for a film of which there is nothing yet. The player in the page goes on for 42 seconds and then gives up (`gaveUp`). A page that has not even begun with the film by then does not get to the server (`outOfReach`): it asks for the title first, and says nothing when no answer comes.
- **The limit for the quality is ours in every message.** Without one the page measures, and that gave 1.5 Mbit/s at home.
  - A film with more than 10 Mbit/s of which nothing has come for 12 seconds is asked for once more with that as the limit. The television in the trial plays HDR10, but the browser in it says that its screen does not, so Google's player takes the H.264 that the server offers as the second choice. A server that is too slow to make that in 4K hands out nothing at all. The first piece took 28 seconds on a busy PC, and 11.5 in 1080p. The page is ended for that, so that the server does not make both.
  - In the trial it took 33.7 seconds until such a film moved with less: 12 of waiting, 4 for the other page, and 16 for the smaller conversion, beside which the large one still ran. Without that beside it, the first piece in 1080p is there after 6.6 seconds on the same PC, and in 4K after 16 to 25. The server says at once what it makes (`TranscodingInfo` in `/Sessions`), and with its first picture how quickly. So it is asked after 8 seconds. When it makes 4K with its processor alone and has no picture of that yet, the film is asked for with less then. All others keep their 12 seconds.
  - A fixed limit for all films in HDR would have been simpler. It would take HDR away from every Chromecast that does show it, and 4K from everybody whose server is quick enough.
- **What the server converts for nobody ends for good.** It takes the requests for the pieces of a film one after the other, and also answers those that the player has given up since, such as those for the beginning of the file and for the first piece. Each of them begins the conversion anew 0.07 to 0.2 seconds after its end, whether a `DELETE` or a stop has ended it. In the trial such a one ran on beside that of the next film. On a television there were one or two of them, and the last began up to 4.2 seconds later. So the app says `DELETE` again after 0.25, 0.75, 1.75, 3.75, 7.75 and 15.75 seconds (`CastServer.endConversion`), and does not wait for the answers: a conversion that has no picture yet takes 5 seconds to end. With three such requests nothing is left after these 5 seconds, where it ran on before for as long as somebody looked. Every play has a name of its own on the server, so one that somebody begins meanwhile stays, there and on any other device. The same happens when the player gives a film up, and when somebody else ends the page.
- **The page tells us first that it has stopped, and the server afterwards.** So the token ends when the server does not list the title there any more, or after 5 seconds.
- **Leaving** is a cut when something plays, or was asked for and is still on its way, and ends the page when nothing does.
  - Other tracks and other places in the queue begin with a stop, so for a second or two after such a choice nothing is on. Whoever leaves then still gets what they chose: the line stays until the page was told to play it. So the app has to be left alone for that moment when it goes out of sight.
  - A page that comes up late is ended when it is there, also when the line has nothing else to do any more. It takes up to 20 seconds, and nobody waits for it.
  - A line that is cut while the page comes up is not made again to end that. The page ends by itself after some minutes without a film.
- **Coming back** joins what plays, starts nothing and ends nothing: only what somebody presses ends the page. When nothing plays there for the person as far as the server knows either, the app forgets it and ends the token. A device that does not answer, or another one at its address, changes nothing: they may only be in another network.
  - **A page that is there and says nothing loads a film.** Its player answers `GET_STATUS` in up to 0.13 seconds, but while it loads only once the first of the film is there: after 0.9, 4.6 and 9.3 seconds on a television, and not within 10 for one in 4K. So no limit for the answer is right. After a second of silence (`CastPlaying.isSilent`) the app takes it that the film which was sent last still loads, shows that one as on its way, and keeps the line, over which the answer comes. The server knows when the page has gone on to another title by itself. What the app keeps of what it sent has the place and the conversion in it for that (`CastSent`), so a stop ends all of it.
  - **Which of the pages at the server is the one on this device** says its ID there. The page makes that of the letters, digits and spaces in the name of the device (`findCastId`). When there are none, as in a Greek name, it says no ID, and the server takes that of the sign-in. A film that is converted has the ID in its address, and that counts first. The same person may well have the same title on in another room, whose place would be lost otherwise.
  - **Whoever comes back may leave again at once.** An idle page is then left alone, as the next title of the queue may be about to begin (`CastLink.isPageKept`), and it is ended only by a stop or by signing out. A title that begins to load in that moment counts like one that was found: the app does not wait for an answer of the page, and does not ask for less of it.
  - A page that is silent for more than a minute, longer than its player tries, is let go of and stays as it is.
  - The same silence of a page that somebody else has put there keeps the app from taking it for free.

**On the pages** one is like any other device: `RemoteDevices.current` is what plays there, with the same strip and the same remote.

- **One list for all** (`DeviceList`), which adds newcomers at its end. A TV is there once when an app is open on it, known by its address. A speaker is never taken for one, because a group of speakers has the address of its first member, which may be that TV.
- **`casting` has the words**, from choosing to the end (`describeCast`): the line of the device while somebody waits in front of the list, the remote and the strip after that, and a message only where neither is in sight.
- **One is on its way at a time** (`RemoteDevices.coming`), with what is to begin there. So the list shows it whenever it is opened, choosing it again only changes what begins, and nobody plays anything here by mistake meanwhile. What a device cannot take is the answer to that choice (`DeviceChoice.news`) and no news about the one in use.
- **Choosing goes on without the list.** The question about a device that shows no proof comes over whatever page is there by then, and goes with the device.
- **Out of sight a line only seems to be there**, because the program may stand still. Where nothing keeps it going (see "Music out of sight on Android"), the line is cut once what was asked for has arrived (`Casts.rest`), and made again when somebody is back. What was over by then is no news.
- **Who chose to leave a device is not brought back to it** (`isLeft`), while its sign-in and what plays there go on until something else is chosen or somebody signs out.
- **The switch is asked at the only two ways out** (`Casts.open` and `Casts.rejoin`), and by the list, which has no search then. Every other way needs a line that these two have made.

**Finding them** is a port as well (`CastSearch`), null on TVs. It looks for exactly as long as somebody listens, and then nothing is left: no socket, no timer. What devices say about themselves comes from strangers, so whatever is damaged, makes no sense, or is only made to keep the app busy counts as not said (`Mdns`, `CastNotices`).

- **Linux and Windows ask by themselves** (`LanCastSearch`), in every network the computer is in, 1, 2 and then every 4 seconds after the last time. That is multicast DNS from a port of our own, so a device answers only us, and other programs that look around lose nothing. Who misses three questions in a row is gone. A device that is in the network twice, by cable and by Wi-Fi, answers with two addresses in turn: it keeps the first until that has been missing for as long. Each time it is looked up anew which networks there are, so a cable, a VPN or sleep in between need nothing more.
- **On Linux the question goes out a second time**, from the port where everybody listens. A firewall such as `ufw` drops an answer to our own port, because it comes from somebody whom nobody asked by name, and lets answers to everybody through. A program can only listen there without taking something away from others when it takes the address of the group and not one of the computer, which Windows does not have.
- **On Android the system looks** (`CastSearch.kt`), and only on phones and tablets. Meanwhile the app holds a lock, without which many phones let nothing through that is said to everybody, to save the battery. Android only finds names, and has to be asked about each, before version 14 about one at a time. A question about a device that has just gone stays open, so the next one gets its turn after 2 seconds, through another manager (`ServiceBook`). Every 10 seconds all of them are asked about again, because Android does not say when one moves to another address, and what is still open is taken back.
  - Before version 14 there is no call for that, and each open question would keep a thread and a question in the system until the app ends. But there Android ends a request by its number and [does not look at its kind](https://android.googlesource.com/platform/frameworks/base/+/refs/tags/android-11.0.0_r1/services/core/java/com/android/server/NsdService.java#291). So a question passes for a search as well, and is stopped like one. Its manager takes no other question after that, and its thread ends.
  - A device that vanishes without a word stays for about two minutes, which is how long Android itself believes in it.
- **On an iPhone, an iPad and a Mac the system looks as well** (`ServiceSearch.swift`), through `dnssd`. That gives the addresses of a device, for which `NWBrowser` would have to connect to each. Its questions stay open for as long as the search does, so a new address or name comes by itself.
  - The owner is asked the first time, and the system turns every question down until they have said yes. It says the same when they have said no. So the app waits a second: by then the question is on the screen, which takes the app out of use, or there is none, and then the app says that they have refused (`SearchRefused`). It asks again every 5 seconds, so a change in the settings shows by itself.
  - A device that vanishes without a word stays until the time that it gave for its address is over. That is two minutes for most.
- **A development version for a computer, an iPhone or an iPad looks on that device only**, and leaves everybody at home alone. A simulated one looks on the Mac around it.

`tool/device/cast_try.sh` walks one device through what the app would ask of it, with the films of test servers, and writes a table of what the device and the servers said. It gives up on whatever hangs, stops when somebody uses the device, and leaves it as it was. The films play with `Casts` and `CastLink`, as in the app. It went over a real television on 24 and 25 December 2026. What the second time found is repaired, and that has only been seen by pretended devices. `tool/device/pretend_try.dart` is one before a real server, to go through a walk without a television.

## Server support

Facts about Jellyfin 12.4 that the client depends on, each covered by a test:

- The playback answer ignores the chosen audio track unless the media source is named too, and then promises direct play of audio the TV cannot decode.
- Opening a channel can take minutes with the server's default settings, because it may examine up to 1 GB of the stream. The app keeps waiting and says so. The server setting `FFmpeg:probesize` (environment variable `JELLYFIN_FFmpeg__probesize=5M`) brought one such channel down to 7 seconds. It counts twice, because the server examines the stream again each time it starts to convert it. 5 MB read all of 36 samples from 10 channels correctly; with 2 or 3 MB the picture size of a 4K channel was sometimes missed.
- Hanging up while a channel is being opened does not stop the server. Only its answer says what to give back, and the server itself never closes a channel that nobody has started to watch. So the app tells whoever waits after 3 minutes that it did not work, but goes on listening for the answer for as long as it runs, and gives the channel back as soon as it is there. That also holds after going to another channel or to another person. After signing out, the server hears of the end of the sign-in only once it has everything back, because it takes nothing back without one.
- A channel that is refused is asked for again each time one of the tuners from before comes back, whoever had it. One that takes longer than those 3 minutes is not waited for.
- What the server found out about a channel it remembers, so the same channel opens within a second the next time.
- What is new in a library and its genres are handed out also to people who may not see that library, and for one that is gone the server answers with what is new anywhere. Only its list of titles is refused. So the app asks for nothing in a library that `/UserViews` has not just named.
- In the rows of what is new, `ChildCount` of a series is the number of its new episodes, on 10.11 at least, and everywhere else that of its seasons. So a page says how many seasons there are only once it has the series itself.
- Signing in again as the same person on the same device revokes the earlier token.
- Reporting that playback stopped also ends a conversion that it names. Then the server answers only after it has deleted the files, two seconds later, and only by then has it noted the place and given back the tuner. So `DELETE /Videos/ActiveEncodings` ends the conversion apart: for a film after the report, which takes 15 ms that way, and for a channel before it, which takes half a second. The same on 10.11.
- A channel is left the old way when the server does not read it itself, which it does unless the tuner has stream sharing off or the address of the channel is an `.m3u8`. The path of an opened channel tells: `/LiveTv/LiveStreamFiles/`. The converter then has its own line to whoever sends the channel. A sender that allows one line may refuse the next channel right after that has ended, because it has not noticed yet. For the same reason a channel that does not open is left alone for 1.5 seconds before the next try, and for as much longer each time. Of a channel that the server reads itself it says that it is open although the sender has refused it, and answers the request for the list with an error. The player of a Samsung TV asks for that list again and again for a minute and tells nobody, so the app asks for it, and lets the player ask only once it is there.
- The list of a channel that opens may only be asked for once at a time. The server answers when it has the first pieces, and a second request waits for the first. When someone leaves meanwhile, the server ends the converter of the first and then starts another for the second, although nobody is there any more. That one keeps the sender's line for a minute, and when the server ends it, it also takes the channel away from a recording that is running. For the same reason the end is told once more when the list still comes after someone has left: the first time may have been before the server had anything to end.
- That report gives a channel back only when its start was reported as well. A channel that was passed over is given back with `/LiveStreams/Close`, as is one watched without a note. With the report alone, 10.11 keeps it open until it is restarted, and so does 12.4 while another device watches the same channel. Using both counts a viewer twice.
- The server converts a video once for each combination of session and user agent. So the player and the app itself, which reads the list of the pieces as well, ask under the same name. Under names of their own, every channel was converted twice.
- The list of the pieces of a channel holds all of them since the beginning, about 94 bytes for each, and the server hands it out only as a whole. The file behind it lies beside the pieces as `hls/<id>/<id>.m3u8` and can be read from any byte on, on 10.11 as well: what is new takes 75 to 170 bytes. Under its proper name, `hls/<id>/stream.m3u8`, 10.11 refuses it.
- Asking for the first byte of a piece of a channel tells how large the piece is. The server goes on converting undisturbed, on 10.11 as well: 675 such requests in 45 seconds changed nothing. It gives a channel's own bitrate only as a guess, and answers `HEAD` with an error.
- Servers may announce themselves on the network with an address that has no `https://`, so announced addresses go through the same steps as typed ones.

Jellyfin 12.x and 10.11. Jellyfin 12 turned off the old sign-in headers by default in September 2026, so we use only the standard `Authorization` header, which both versions accept. The current API has 364 operations; the client is generated from it and pinned to a version.

### Requests with Seerr

Tried with Seerr 3.5.2 and Jellyseerr 2.7.3. The rules are in `packages/core/lib/src/requests`, and only `seerr_client.dart` there talks to it. A title that is not in the library is an ordinary item whose id begins with `tmdb-`, so rows, cards and grids take it as it is.

- Signing in with Quick Connect takes 0.2 seconds and nobody sees a code: Seerr asks Jellyfin for one, and the app approves it as the person who is signed in. Seerr has this since 3.4. Older ones, and servers with Quick Connect off, need the password once.
- The session is a cookie. It lasts 30 days, and every call moves the end on without sending a new cookie, so the date in the cookie is of no use. It survives a restart of Seerr, and does not need Jellyfin.
- 403 means that the session has ended, or that a right is missing. `GET /auth/me` tells which: it still answers when only the right is missing. The app then signs in again once, for all calls that wait. 202 to a request means that there was nothing to request.
- Up to 3.5.2 a single failure of its database can leave Seerr unable to keep anyone signed in until it is restarted. Signing in then answers 200 without a cookie. The app says so and does not try again by itself.
- Seerr does not know the age limits of Jellyfin, and signing in creates an account there. So the app does not even sign in for people who have a limit.
- 4K has a state of its own (`status4k`). A film whose download failed looks as if it were on its way in lists, or as if nobody had requested it. Only its page has the requests, and with them the reason.
- `downloadStatus` alone means nothing, because it stays after a request was deleted.
- For people without a limit on requests, administrators get `limit: 0`, and everyone else no `limit` at all.
- More seasons for a request that still waits are sent with `PUT`, which replaces the list. Once it is approved, Seerr answers 409.
- What was approved can be taken back by those who decide. For the person who requested it, 3.5.2 refuses.

Pictures come in one of three ways. The app tries them in this order once each time it runs, beside the first question that has pictures in its answer:

| Way | Works |
| --- | --- |
| `/imageproxy/tmdb/…` at Seerr | Since 3.5.2 only with "Enable Image Caching", which is off at first. Before that always |
| `/_next/image?url=…` at Seerr | On both versions, whatever the setting, but nobody promises that it stays |
| The picture service on the internet | Needs internet on the TV, and tells that service what is looked at |

What it costs, with 50 ms for every way to a server and back, and on top what Seerr 3.5.2 took on a PC for each question. Taken with a clock that only runs in tests, so without the time a TV needs to draw:

| | Until | Questions to Seerr |
| --- | --- | --- |
| Start without Seerr | | 0 |
| Start with it | The rows are there as fast as without. The number that waits 95 ms later | 2, for whoever decides 3 |
| Search | The rows of the library are there as fast as without. The last one 170 ms after them | 1 |
| Page of a film, a series or a person of ours | Nothing until someone goes down to the rows. The last one comes 155, 70 or 85 ms after that, and up to 300 ms more to look for its 20 titles on our own server | 3, 3 or 1 |
| Page of a title that is not there | 100 ms, the last row 70 ms later, and up to 300 ms more as above | 4 |
| Discover | The first cards after 150 to 220 ms | 4, for whoever decides 6, and one for each row and each title someone requested |

The first of these pages takes up to 40 ms longer, for finding out about pictures.

- Seerr answers for a title with everything it has, 100 to 125 KB, whatever is wanted of it. There is nothing smaller for a card of which only the number is known. So those are asked for four at a time, and once, nearest to the highlight first (`TitleCards`).
- Jellyfin cannot be asked for a title by its number at TMDB, only by its name, so each title that Seerr calls missing is a search of its own. Four go out at a time. In a library of 10,000 titles one takes a PC 50 to 70 ms of work and all of them 0.4 s, and a small server several times that. So this waits until someone goes down the page.
- Such an answer is read outside the thread that draws. What is left for that thread takes 0.1 ms on a PC at most.

Not tried yet: Seerr behind https, below a path or behind a proxy with its own sign-in page, and Seerr 3.4 itself.

### Faster channels with Dispatcharr

Measured with recordings of real channels, replayed at the speed they came in through Dispatcharr 0.34.1 and Jellyfin 12.4. Times are from choosing the channel until the server has the first piece of video. The server examined at most 5 MB of each stream, see above.

| | HD, 9 Mbit/s | News, 2.3 Mbit/s | Film channel, 1.3 Mbit/s |
| --- | --- | --- | --- |
| New Client Buffer 0 | 10.2 s | 12.2 s | 26.0 s |
| New Client Buffer 5 or 10 | 6.9 s | 8.1 s | 17.9 s |
| Back within a Channel Shutdown Delay of 20 s, New Client Buffer 10 | 0.4 s | 0.3 s | 2.8 s |

Real channels were played on the Frame afterwards, for over a minute each. The HD and the news channel never stood still. The film channel did twice in its first half minute, 5 seconds in all, because its video can only be cut every 10 seconds.

Dispatcharr collects about 1 MB before it lets the first viewer in. With a New Client Buffer of 0 that viewer starts after it, and waits for as much again. A channel that is kept open uses one of the provider's connections for that long.

## Feature plan

What is there already, compared with the official app: [parity.md](parity.md).

Each phase ends with something usable on the TV.

| Phase | Contents |
| --- | --- |
| 0. Prove (done) | Probe app on the real TV: HLS, 4K HDR, AV1, live streams, scrolling frame rate |
| 1. Watch (runs on the TV) | Server discovery, Quick Connect, password sign-in, multiple users and servers, home, libraries, details, search, direct play and transcoding, resume, next up |
| 2. Watch well | Audio and subtitle choice, chapters, seek previews, intro and credit skipping, multiple versions, extras, trailers, in-app PGS and ASS subtitles |
| 3. Live TV | Channels, programme guide, recordings, one-off and series timers, pause and rewind |
| 4. Everything else | Music with lyrics and instant mix, photos, playlists, collections, favourites, SyncPlay, remote control from other devices, plugin channels, books and comics where a TV makes sense |
| 5. Next platform | Android TV, which proves the shared code and gives a fast development target |

Server administration stays in Jellyfin's web dashboard until there is a phone or desktop client to put it in.

## Quality bar

- **Rules** are unit tested in `core`, without a device.
- **Every player** passes the same contract suite: open, seek, switch tracks, suspend, resume, fail, recover, and race each of those against the others.
- **Every screen** has a remote-control test: all controls can be reached with the arrow keys, Back always works, and focus is never lost after a refresh.
- **Real servers**, 10.11 and 12.x, run in containers with generated media for integration tests.
- **The real TV** runs the probe as a regression suite before each release. Development builds, which say so under Settings, send results, errors and screenshots to the PC by themselves, and take new test plans from it without a reinstall.
- **Targets on the Frame**: 60 frames per second while scrolling, including the first time posters load; no missed key presses; stable memory across repeated playback.
- **Speed** is measured before and after a change that is meant to help. With `tool/device/bridge.py serve` running and a development build signed in on a test server, `tool/device/tour.py run <server folder> <table> --against <earlier table>` opens the app, moves around, searches, plays and changes channels, five times each, and says what became quicker or slower. For a single press, `bridge.py key right` and then `bridge.py times` say when each thing was on the screen.
  Without a TV, `tool/device/run_here.sh <server folder>` runs the same app on this PC. Its times leave out painting and the player, so they only compare two ways of doing the same thing.
- **An Android device** is measured by `tool/device/measure_android.py run <address> <folder> <server folder>...` without anyone's help, in half an hour at most: what it says it can play, a channel of each kind, a recording that is still running, one film of each kind of video and sound, Next five times, four ways for Flutter to draw, and leaving during a film. It ends with a table and with what only eyes and ears can tell. It makes no sound, and gives the device back at once when somebody takes the remote. It watches the remote with `getevent`, because that names only keys that somebody pressed, and none that a program sent. Android itself puts in those from the remote of a TV that the device is plugged into (HDMI-CEC), and those from a phone. So the app is asked for them, which leaves out what this PC presses. What puts the device back waits on the device itself, so a lost connection does not keep it from doing so. The measuring ends then too, also when the connection comes back, because nobody would hear the remote any more. How the film got on, the app does not know. Android counts the pictures of each layer on the screen itself, from version 10 on (`dumpsys SurfaceFlinger --timestats`).

## What has been proven so far

Tested on the real Frame on 22 December 2026, with generated clips.

| Check | Result |
| --- | --- |
| A Flutter app installs and runs on Tizen 6.0 | Yes, 8.2 MB, using 60 to 70 MB of memory |
| Scrolling a wall of 280 posters | 60 frames per second, every frame on time. A first run that also downloaded the posters managed 50 |
| Direct play | H.264 1080p, HEVC 4K HDR10, AV1 4K 10-bit, in MP4 or MKV as tested |
| Audio | AAC, AC3 5.1, E-AC3 5.1, FLAC. Two audio tracks are both listed |
| Subtitles | Text embedded in an MKV reaches the app |
| Transcoded HLS and live HLS | Yes, starting in 0.6 to 2.6 seconds |
| Remote control during playback | 14 key presses received over video |
| Seeking | About 0.4 to 1.3 seconds normally, up to 10 seconds when the network dipped |
| 1.5x speed | The video speeds up. Samsung's documentation says sound is muted, which is not yet checked |

The first real version was then checked on the same TV against a Jellyfin 12.4 test server.

| Check | Result |
| --- | --- |
| Sign-in | Typed address and Quick Connect. The sign-in survives an app update |
| Moving along a shelf | No dropped frames |
| Direct play | Pause, skip, audio track change and text subtitles, without reopening the video |
| Conversion | A lower quality, and a DTS film with only its sound converted. The server stops converting on leaving |
| Next episode | Offered with a countdown, then plays |
| Another app takes over during a video | The player is released and the position reported. Coming back carries on from there |
| Opening and closing a film six times | Memory stays at 64 to 66 MB |

HDR and live TV were checked the same day, with the whole app and, for the kinds of HDR, the probe.

| Check | Result |
| --- | --- |
| HDR10, HDR10+ and HLG in HEVC and AV1, Dolby Vision 7, 8, 10.1 and 10.4 | Played untouched, and the TV reports the right kind of HDR |
| HDR10 in VP9 | Noticed as pale within 2 to 3 seconds and converted. The second time it is converted at once |
| Dolby Vision 5 | Converted, in the right colours |
| Dolby Vision 7 with TrueHD | Only the sound is converted |
| Typing 3 and 10-2 over a channel, and 5 in the guide | Goes to channels 3, 10.2 and 5. The keys were sent by the PC |
| A running recording | Starts at 0:00 within 2 seconds, also from the channel that is on. Jumps take 0.2 to 0.7 seconds, and "Go to live" ends 12 seconds before the end of what there is |
| A channel | Pauses, goes back to the moment it was opened, and returns to live |

Long films were checked on 23 December 2026, with 90 minutes of 4K in HDR10 at 26 Mbps from an MKV file.

| Check | Result |
| --- | --- |
| Half an hour in one go | The picture stands still once, for 3 seconds, when the Wi-Fi is gone for 17. Memory stays at 61 to 69 MB, and subtitles are where they belong |
| Paused for 12 minutes | Goes on 0.4 seconds after the key |
| The end | Closes by itself and counts as seen |

Not yet checked: how surround sound is output; the number and media keys of the real remote; standby and Art Mode; libraries with many thousands of titles; any other TV.

The first version for Linux was tried on 23 December 2026, on screens that exist only in memory.

| Check | Result |
| --- | --- |
| Sway 1.12 on a PC (Wayland), signed in to a Jellyfin 12.4 test server | The home screen is there with its first pictures 0.3 to 0.9 seconds after the start |
| Ubuntu 22.04 and Debian 12 in containers (X11, Openbox, graphics in software) | It starts, and comes back at the size and place it was closed at, also filling the screen |
| Closing the window while a pretended film plays | The server knows the place 0.2 seconds later. With a server that does not answer, the program is gone after 3 seconds. The window is gone at once |
| Closing right after the start, 80 times | No crash |
| Typing with Fcitx 5 in a Debian 12 container, Japanese (Mozc) and Chinese (Pinyin) | Its window stands below the cursor. The arrows, digits and Enter choose words, and only the next Enter goes on. It stays out of passwords |
| The first use with real keys and with a real pointer, on Sway: address, wrong password, right password, the browser, a second person, a PIN | Every step can be done with either, except that letters and PINs need the keyboard |
| Starting it a second time | The first one comes to the front on X11. Sway marks it, or shows it if it is set to do so |
| Films in H.264, HEVC, VC-1, WMV and Xvid, up to 4K HDR10, with AAC, AC3, E-AC3, DTS and TrueHD, on a PC that was busy with other work | All play untouched, decoded by an Intel chip, on Wayland and on X11. A moving picture is there 0.15 to 0.35 seconds after OK. One core works 6 to 21%, also on a screen in 4K. A few pictures come late at the start, and none afterwards |
| The same without a driver for decoding (VA-API) | The processor decodes. 1080p takes 14% of a core and 4K in HDR a whole one, and nothing comes late either |
| Jumps of 30 seconds in a 4K film of 90 minutes | 0.05 to 0.08 seconds, to the exact picture |
| A channel | A picture 4 to 9 seconds after OK, of which about 3.7 are the first piece of the HLS stream. It pauses, goes back and returns to live, and so does a running recording |
| HDR10, HLG and Dolby Vision 8.1 as test cards | The same colours as cards made without HDR |
| Picture and sound of a film with flashes and tones | The picture is about 40 ms behind the sound, and a part of that comes from measuring it |
| The server away in the middle of a 4K film | It plays on for 50 seconds, then says that the server cannot be reached. "Try again" goes on at the same place |
| Ubuntu 22.04 and Fedora 45 in containers without a player, codecs, a graphics chip or sound | A film plays there, decoded by the processor and without sound |
| The AppImage in bare containers with Ubuntu 22.04, Debian 12, Fedora 45 and Arch, on Wayland and on X11 | It starts on all four. On Arch, whose driver knows the Intel chip of this PC, that chip decodes H.264 and HEVC in 4K and HDR from inside it as from outside |
| The AppImage without FUSE, without GTK, without a graphics driver, and on Ubuntu 20.04 | Without FUSE its own opener says so in English, in the terminal only, and the app runs from the folder that `--appimage-extract` makes. For the others the app says what is missing |
| A film in 1080p where the processor draws, on four cores | 0 to 4 pictures late in 23 seconds, with 0.6 to 0.9 of a core. Before, 128 to 345 were left out |
| Media controls on a bus of their own: a film, a channel, a song, an audiobook | What plays is right, and play, pause, seeking, the next one, volume and speed do what they say. The name and the picture are gone after stopping, after closing, and after the app was killed the name is too |

Not yet checked on Linux: GNOME and KDE, and with them the media keys and the panels that show what plays; programs that put AppImages into the menu; a real screen with a real keyboard; several screens; a screen that really stays on; real loudspeakers; graphics chips of AMD and NVIDIA; Dolby Vision 5, which the test server is too slow to convert in 4K.

The first version for Android TV was tried on 23 December 2026, in emulators of Android TV 16 and Android 9 with the graphics chip of a PC.

| Check | Result |
| --- | --- |
| Signing in to a Jellyfin 12.4 test server with arrows, OK and Back alone, then the home page, a library, a title, the search, the settings and the licences | Works on both |
| All keys that the app knows, from a pretended remote | All arrive. A held one repeats after 0.4 (Android 9: 0.5) seconds, then every 100 ms |
| Start, on a PC that did other work as well | The home page after 0.22 to 0.44 seconds, all its pictures after 0.36 to 0.63 |
| Start from the menu of Android TV, filmed | The menu fades into the page. Nothing white in between |
| Holding Down in a library, once it has been scrolled before | 60 pictures a second at best. While the PC was very busy a tenth of them came late, with Flutter as a surface and as a texture |
| Back, Home, the screen off and on, a second start | It comes back in 0.1 to 0.3 seconds, as it was left |
| Ended by Android while away | Starts on the home page, everybody signed in. A film that was on is there, paused to the second |
| Turned, 720p, 4K, other sizes of text and of the screen, another language | The page stays, with the highlight where it was |
| Another time zone while it runs | The clock is right from the next minute on |
| A copy in the cloud, and moving to a new device | Android refuses the first and finds nothing to take along for the second |
| The search for servers on Android TV 16, with a pretended one | Found |
| `tool/setup.sh android` and `tool/build_android.sh` in a new clone | 3 minutes. The file from `tool/release.sh` starts on Android TV 16, which translates the 64-bit half |
| From OK to a picture, on a PC that did a lot of other work | A file as it is: 0.3 to 0.6 seconds, also from the middle and after a theme video, and up to 2.1 while the PC was at its busiest. Converted: 0.9 to 3.8. A song: 0.1 |
| Jumps in a film and in a running recording | 0.1 to 0.7 seconds, up to 1.0 while the PC was at its busiest |
| A film with other sound, ASS and PGS subtitles, 1.5 times as fast, in all three sizes of the picture, and with pixels that are not square | Right |
| Films in HDR10, HLG and Dolby Vision, with TrueHD or DTS, in VC-1 and WMV | The emulator has neither the screen nor the decoders, and the server converts what it has to |
| Files with Dolby Vision 5 and 7 given to the player directly, without a server | Refused at once |
| A channel, rewinding and going back to live, ten channels in a row | Works. 7 to 15 seconds each, most of it until the server has a first piece |
| A running recording from its beginning, with jumps and going to live | Works |
| An album, theme songs and theme videos | Work. Nothing of a theme stays on its page once it is over |
| The Home key during a film, and back | Paused at the same place, with its picture |
| Pictures left out of eight films, about ten seconds of each with a jump | None of three, and 1 to 25 of the others, the most while the PC was at its busiest |
| Memory with a film, and after ten channels | 105 to 111 MB of its own |

How it gets along with the rest of the device was tried that night with the real player, in the same emulators:

| Check | Android TV 16 | Android 9 |
| --- | --- | --- |
| Home during a film: the decoder, the sound and the entry among what plays are free for others | After 0.5 to 1 second, on a busy PC | After 0.4 seconds |
| The server after that | Nobody watches, and the place is right | The same |
| What the app does in ten seconds out of sight | 0.02 seconds of one processor | Not measured |
| Coming back | Paused on the same second, with the picture | The same |
| Android ends the app in between | Paused on the same second. An album too, and Play goes on | A film the same |
| "Don't keep activities" in the developer options | Paused on the same second | Not tried |
| Somebody closes the app in between | Nothing is on | Not tried |
| A call | Has no phone | Pauses while it rings and while someone talks, then goes on by itself |
| Another app takes the sound for a moment, or for good | The same as on Android 9 | Pauses and goes on, or stays paused. Someone's Pause in between stays, and Play takes the sound back |
| Another app only talks over it | The same as on Android 9 | Goes on |
| 720p, 4K, densities from 213 to 640, text twice as large, bold text | The home page is the same, dot for dot apart from the resolution | Not tried |
| The edges cut off by 2.5 %, laid over 909 pictures of every page | Half of the letters beside a long library are gone, and nothing else | |

Not yet checked on Android: any real device, and the 32-bit half of the file. What only a device can show is how quick it is with a slow chip, whether surface or texture is quicker there, the keys of real remotes, how it wakes from sleep, and the search for servers over real Wi-Fi. For films that is also HDR and Dolby Vision on a screen that has them, 4K, sound that goes on to a TV or a receiver, the screen changing its rate, and decoders that show nothing.

The first version for the Mac was tried on 23 December 2026, on a MacBook Pro with an M3 Pro and macOS 26.6. Except for a minute while nobody was there, it stayed behind the windows of its owner.

| Check | Result |
| --- | --- |
| Size, with the player | The app has 44 MB, of which Flutter is 15 and the player 19. The download has 16.5 MB |
| Signing in, a second person, home, a library, a film, the search, the settings, one zoom level up and down, windows from 640 × 360 to 1600 × 700 | Every page looks as it does on Linux |
| Closing the window with Cmd+W, and opening the app again | The same page is there. Without a window the app takes 0.01 seconds of the processor in half a minute |
| Every item of the menus, signed out, signed in and without a window | Grey where it would do nothing, and the keys work |
| Ending it about 20 times, and starting it again right after | No crash, the window is where it was, and opening it while it ends gives a new one |
| Starting a second copy | It hands over to the first in 0.6 seconds |
| Full screen with F and with Ctrl+Cmd+F, turning back halfway, and closing the window in it | It ends up where it was last sent. The window comes back as large as it was |
| Letters typed as key events, in the search and right after the settings | They arrive |
| Clicks that go through AppKit like those of a real mouse: signing in, the names at the top, a title and the menu of its other button, and the line of a film, clicked and dragged | They arrive. Until 24 December none did. The checks before had given them to Flutter directly, which hid it |
| The field for a PIN | macOS lets no input methods for other scripts into it |
| Keeping the screen on | `pmset -g assertions` names the app for as long as it was asked to, and no longer |
| Being told that the Mac is about to sleep | It answers within a few milliseconds |
| The first page for a minute, on a screen with 120 pictures per second | One picture is drawn, for the clock. That takes 0.05 seconds of the processor |
| Memory | 130 to 190 MB. On Linux about 150 |
| The download, marked as one from the internet | macOS refuses it until someone allows it, as the README says. Its files are whole |

`tool/device/tour.py` went the same way on both, five times, in windows with about as many dots. The figures are milliseconds, the middle and the worst. They do not say which is quicker: the PC is the test server for both, and was busy with other work, with half again as much as it can do at once during the first run and with three times as much during the second.

| | Mac | Linux |
| --- | --- | --- |
| Start until the first page | 251, 279 | 777, 910 |
| Start until its pictures | 360, 552 | 1067, 1227 |
| A step along a row, until something moves | 10, 24 | 17, 26 |
| The slowest picture of a step | 4, 17 | 10, 120 |
| A library, until its page and until its posters | 38, 39 and 49, 164 | 32, 111 and 85, 216 |
| A film, until its page and until all about it | 33, 57 and 110, 151 | 25, 29 and 170, 293 |
| The search, until it is open | 26, 43 | 22, 32 |

In twenty steps the Mac left out no picture. Linux left out none in most, and six in the worst.

The player came to it on 24 December 2026, on the same Mac. Its own screen gets brighter than white. The test servers were on the Linux PC, on the other end of an SSH connection. Nothing was ever heard: mpv played into nothing, or into the real output with the sound turned off.

| Check | Result |
| --- | --- |
| The promises of a player (`tool/test_players.sh`), with mpv itself | All kept |
| mpv at the start of the app | It is ready within 7 ms, beside what the app does then anyway. Nothing waits for it |
| Films as cards in HDR10, HLG and Dolby Vision 8.1 | The layer is in PQ and names 1000 nits, and macOS lets the screen go from 1 to 16 times its white. The colours are at most 1 % off what the cards should have |
| The screen after a film in HDR | Back to ordinary after 12 seconds |
| Dolby Vision 5 | Converted by the server, in the right colours |
| Bars of known brightness on the layer, for a film that names none | In a picture of our own window, which shows no more than white: with 1000 nits macOS leaves them as they are, and with the 10,000 of mpv they have about 30 % less light |
| What the graphics chip decodes | H.264, HEVC, VP9 and AV1, all with 8 and 10 bits. MPEG-2 and MPEG-4 go to the processor |
| AV1 in HDR where the chip does not decode it, pretended to mpv alone | The processor takes over. 4K with 60 pictures a second and about 50 Mbit/s took 1.7 of its 12 cores, 2.7 with film grain, and 8K with 24 took 2.9. No picture was left out. The chip itself left out about 20 of 240 of the one with film grain, and none of the others |
| From OK to a moving picture | 0.14 to 0.15 seconds, in HDR 0.19 to 0.23. The first film after the start up to 0.46 |
| Jumps in a film of 90 minutes in 4K and HDR | 0.04 to 0.4 seconds |
| Pictures of 4K films with 24 and 60 a second | None left out. 240 of 242 stayed for exactly as long as they should, and 300 of 304 while menus moved above them |
| Work for a film in 4K and HDR | 27 % of a core and 34 % of the graphics chip. As a texture of Flutter it was the same. With 60 pictures a second 57 % of a core |
| Dragging the edge of the window, full screen, the Dock and back | The picture goes with it. While macOS makes the window fill the screen, there is no new one for 0.6 seconds |
| Quitting in the middle of a film, 15 times | No crash |
| A channel | A moving picture after 7 seconds, of which the server takes 3. It goes back to the beginning |
| The real output for sound, turned off | It opens, and picture and sound stay together |
| Another output, and none at all, pretended to mpv alone | The other one is used after 0.2 seconds, without a loss for the picture. With none it plays on in silence and says so, and the sound is back 1.5 seconds after there is one |
| HTTPS | A server on the internet with an ordinary certificate is let in. The same one by its bare address is refused, and so is one that made its own certificate |
| Media controls, asked for and pressed inside the app: a film, a song, a channel | What plays is right, and play, pause, the next one and jumps do what they say. After stopping nothing is left |
| The download, opened in a folder of its own | It plays, and only its own libraries are loaded |

Not yet checked on the Mac: how bright and how loud it really is; a window that goes to another screen, or to another space; headphones that are really pulled out; real media keys and what macOS shows of them; the place of a film when the Mac sleeps; a real sleep, and logging out; a real input method and a password manager; the browser; the question about the local network; macOS 12 to 15 and other Macs; opening a download. What macOS asks then is described after Apple's own help.

The first version for iPhone and iPad was tried on 24 December 2026, on a simulated iPhone 17 Pro and a simulated iPad Pro 11-inch (M5) with version 26.5. It played nothing then. No real device has seen it.

| Check | Result |
| --- | --- |
| Size | The file has 9.4 MB, and the app 21.5 once it is installed |
| Signing in with fingers, home, a library, a title, the settings, the search, a menu, on both | All right. The keyboard never hid a field |
| Turning the iPhone to both sides on these pages | Nothing to read or touch is below the notch |
| The iPad as a window of 375 × 642 points, in full screen again, and on its side | The page begins below the buttons, also when they grow |
| Arrows, Return, Escape, Cmd+F and typing on a keyboard | All right |
| A pointer, the other click and a trackpad, on the iPad | The highlight goes along, a menu opens, and lists scroll as in Apple's settings |
| Home and back, lock and back | The same page |
| Killing the app during a film | The film is opened again. After closing it with a finger it is not |
| A warning about memory, and going out of sight | The kept pictures go from 9 MB to none |
| Installing over the last version, and starting again | Everybody is still signed in. A folder with another name is thrown away |
| The start, filmed | Nothing white, and no jump of the colour |

The manners of the app were tried later that day on the simulated iPhone, with a player for the trial that counts the time and plays silence. A simulator keeps an app awake for good once it has had the sound, and shows no buttons on its lock screen, so these were pressed by a small program (`MRMediaRemoteSendCommand`).

| Check | Result |
| --- | --- |
| Music with the app out of sight and the screen off | It goes from song to song. Title, artist, picture, length and place are on the lock screen and in the Dynamic Island |
| Play, pause, next, last, a jump and a place, pressed out there | Each does what it says. Play also after 45 seconds of pause, and after the line to the server was cut in between |
| A film and Home | The server hears the place 60 ms later, and with 4 seconds of delay all the same. The lock screen has nothing left of it, and Play there does nothing. Coming back shows the film paused |
| What iOS says about a call, another app and headphones, sent by ourselves | It pauses each time, and goes on only after a call that began while it played and that iOS says may be followed by it |
| Home without anything that plays | iOS notes the app as stopped 1.3 seconds later, and 11 to 12 with the time that it asks for now. No question goes to the server after that |
| A pretended server on the Mac itself that only answers the second question | Asked again after 3 seconds, and listed |
| A page of the web | Opens in Safari, with the way back |
| Larger texts of iOS, up to the third of the five sizes for accessibility | The app follows, also while it runs. Once out of several times it did so only after a new start, and nobody knows why. On the page for choosing a server a line runs out of the screen |
| What a screen reader gets on home, a title, the settings and over a film | Everything has a name, in order. Cards, rows and buttons said it twice, which is put right |

The player was tried later that day on the same iPhone, over the network and with a server on a PC that was busy with other things. How long the server takes says little about one at home, and a simulator says little about a device.

| Check | Result |
| --- | --- |
| `tool/test_ios_player.sh`, the promises that every player of ours keeps | All pass |
| From pressing play to a moving picture, films that the server repackages, in H.264, HDR10, HLG and Dolby Vision 8.1 | 0.4 to 0.9 s. The first film after a start took 2.4 s |
| The same with an MP4, which comes as it is | 0.6 s |
| Films with DTS, TrueHD, VC-1 and Dolby Vision 5, which the server converts | 1.0, 2.9, 6.3 and 24 s. The last is in 4K |
| Jumps in a film | 72 to 120 ms, to the very picture |
| Sound tracks, in an MKV and in an MP4 | The one that was chosen, and the film goes on where it was |
| Styled subtitles and pictures of Blu-ray discs, upright and turned | Where they belong on the picture |
| A channel | 6 to 15 s until it plays. Most of that is the server, which tunes in and then makes the first piece |
| Winding a channel back, and back to live | 67 ms, and 340 ms |
| An interlaced channel | Converted, and no combs |
| Ten channels one after the other | Every one came, one of them only after more than 30 s, and the app took 313 MB at the end |
| A recording that still runs | From its beginning, to the newest place in 410 ms and back in 460 ms |

Not yet checked on iPhones and iPads: everything of the three tables on a real device; HDR, Dolby Vision and Atmos on a screen and a loudspeaker that have them, and AV1; a server that stops answering while a film closes; how quick it is, because the simulated build is one for development; a signature by AltStore or SideStore, and the next one a week later; a backup, and a move to another device; a real keyboard, mouse and trackpad, and whether they are noticed when they come and go; the question about the local network and its refusal, which a simulator does not know; what iOS says about its networks, with a VPN too; a real call, alarm and headphones; music that is paused with the screen off, which iOS should stop as well; versions before 26.5; a password manager; VoiceOver itself. On the page for signing in the simulator names the wrong places for the people in the list, while fingers find them where they are.

**A real iPad** has two halves: what it can try by itself, without a sound and with nobody there, and what takes hands, eyes and ears.

By itself, in less than 20 minutes, with a build for development. `DEV_BRIDGE=http://<this PC>:<port> tool/build_ios.sh` makes the file, and `tool/device/install_ios.sh put <name of the iPad> <file>` puts it there, in Terminal on the Mac. Then, on this PC, `BRIDGE_PORT=<port> tool/device/measure_ios.py` with the folders of the test servers waits until somebody has opened the app, has allowed the local network and has put the iPad down, with nothing playing, open to read or being typed. It goes through opening the app, pages, scrolling, films of every kind, jumps, subtitles, a channel, a running recording, music out of sight, and leaving and coming back, and writes one table, with heat and memory after each. Every part can be run alone. It ends at the first touch in the app.

A touch is the last word. The app closes by itself then, half a second later and also when the PC is gone or waits for something. The round tells it to close as well, and only after that tidies up on the test server. Whatever fails there, nothing more is asked of the app or of the Mac. When the Mac was just opening the app, the round waits for that and closes this one too. `devicectl` gets 45 seconds for it, fewer than the round waits: otherwise it could open the app when the round had long ended, as nothing calls back what already runs on the Mac. The keyboard on the screen belongs to iOS, which tells the app of no touch there. So a letter that the bridge did not type counts as a touch, and other keys of it do not. In a simulated iPad it was gone half a second after the round had heard of the touch, or sooner: in a film, while a channel tuned in, in a running recording, with a server that had fallen silent, and when somebody opened it while it was out of sight. Not yet seen on a real one: that, and that `devicectl` really brings the word to the app.

Whoever has the iPad may be signed in to a server of their own in that copy. So the round first opens the app anew with `-apart`, which only a build for development knows (`Folders.swift`): it then keeps everything in a folder of its own, as if it was just installed. `devicectl` only hands that word on after a `--`, and takes it for options of its own without one. No other start sees that folder, and the next one without the word throws it away. The app also closes itself there when the bridge has said nothing for two minutes, so that a round that broke off leaves nobody in front of a test server. On a real device the bridge removes nobody outside of that folder.

Whoever has the iPad has to know that the round is about to begin. While the app is out of sight, at each start and for up to a minute with music and after leaving a film, it does not notice that somebody uses the iPad, and comes back in front of what they opened.

With somebody there, and the file that everybody gets, in the order of what is worth most:

| Minutes | What | What says how it went |
| --- | --- | --- |
| 3 | A film in HDR10, one in Dolby Vision and one without, beside the app of a streaming service | By eye: as bright, and the same skin and sky |
| 2 | A film with speech, from the loudspeakers and over AirPods | By eye and ear: lips and voices |
| 3 | A podcast in another app, then a film here, a pause, and back out of the film. An alarm in the middle of it. AirPods back into their case | By ear: the podcast goes on only at the end, the film after the alarm and not after the AirPods |
| 3 | An album with the screen locked, and all buttons there. A pause of two minutes, then Play | By eye |
| 3 | Wait 20 seconds before allowing the local network. Later turn it off in the settings, look at the page for choosing a server, and turn it on again by the button there | The server is listed, then the page says that it may not look, then it is listed again |
| 3 | Sign in a TV by its code, from the couch and upright, then on its side | By eye: the picture is upright and quick, and the TV has whoever was chosen |
| 3 | A film, then the Home Screen, another app, and back. In the small window: pause, a jump, the end of an episode. Then the screen locked while it is there | By eye: the picture moves into the window and back without a jump, the next episode comes there |
| 10 | A film of 3 GB that it plays as it is, the screen off at once, and the app opened ten minutes later without the server. The same with a game that takes much memory, and with an MKV film | On this phone: the film is whole, and the MKV one goes on where it was |
| 1 and a night | A favourite marked in plane mode, the app left without closing it, plane mode off, and the iPad on its charger until the morning | It is a favourite in a browser in the morning. That is iOS's to decide, so one night without it proves nothing |
| 3 | Home, a library, a film and the guide with the fingers | Whether anything is too small, too large or hard to hit, and whether scrolling feels like that of other apps |

The first version for Windows was tried on the same day, on a gaming PC with Windows 10 22H2 and one screen of 1920 × 1080 at 100 %. It played nothing then.

| Check | Result |
| --- | --- |
| Size | The installer has 11.4 MB, the zip 12.8, and the app 36 once it is installed |
| Signing in, a second person, home, a library, a film, the search, the settings, zoom levels from 90 to 125 %, two sizes of the window | Every page looks as it does on Linux |
| Names in Japanese, Chinese, Korean, Arabic, Hebrew, Thai, Hindi, Greek, Russian and Czech | No sign is missing. A few signs of simplified Chinese come thinner than the others beside them |
| Starting it a second time, also behind another window or put away | The first one comes to the front, and the second is gone after 51 to 63 ms |
| Closing the window | It is gone after 6 ms and the program after 46. Fourteen times right after the start: no crash |
| Being told that Windows shuts down, and that the PC sleeps and wakes, as messages to the window | It ends after 32 ms. Before sleeping the line to the server closes within 5 ms, and comes back once someone is there |
| F11, Alt+Enter, Alt alone, Alt with a letter and with the space bar, arrows, zoom, Ctrl+F, the button for Back on a keyboard, all as real keys, and the one on a mouse as a message | Each does what it should, and Windows never beeps |
| The window put away, made large, on a half of the screen, larger than the screen, on a screen that is gone, saved at 150 % | It comes back in sight and in the same size |
| Out of full screen when a video ends, with the window closed, put away, behind another, made large, on a half of the screen | It stays closed, away or behind, and comes back as it was |
| The same on a screen of another scale, with a build that pretends there is one | It comes back as large as it looked |
| The first page for 40 seconds | No picture is drawn, and the processor does nothing |
| Memory | 99 MB after the start, up to 140 in use |
| `icacls` on what is kept | Only the account and the system |
| `powercfg /requests` while the screen has to stay on, and after | Names the app, and then no longer |
| Installing, updating a copy that runs, removing one that runs | 1.3, 2.2 and 1.1 seconds. It runs on when someone answers No to removing it. Everybody stays signed in. What the PC knew of before, it knows of after |

`tool/device/tour.py` went the same way as on the Mac, three times, with the test server on the Linux PC. The figures are milliseconds, the middle and the worst, and for the start the quickest and the slowest.

| | Windows |
| --- | --- |
| Start until the first page | 148 to 247 |
| Start until its pictures | 285 to 471, once 543 |
| A step along a row, until something moves | 15, 17 |
| The slowest picture of a step | 2, 6 |
| A library, until its page and until its posters | 9, 13 and 33, 102 |
| A film, until its page and until all about it | 14, 20 and 83, 141 |
| The search, until it is open | 12, 16 |

In twenty steps along the rows no picture was left out. All of this took longer on Linux, as the table above shows, but on a PC that was busy with other work. So it does not say which is quicker.

The version that plays was tried on 24 December 2026, in a virtual Windows 10 (LTSC 2021) with one screen of 1280 × 800. It has no graphics chip: the processor decodes and draws. The gaming PC did not answer that night. So no real graphics chip, no screen with HDR and no loudspeaker has had any of this yet.

| Check | Result |
| --- | --- |
| Size | The installer has 19.6 MB, the zip 24.9, and the app 63 once it is unpacked |
| `test/players` | All 33 promises kept |
| A film with its controls, a menu, a message, and subtitles as text, ASS and PGS | Right, and see-through where it should be. A picture of the window has all of it |
| Playing for 14 times, and stopping | Between two of them there are as many handles and threads as before |
| 60 changes of size in a row | 2.1 seconds. Without the layers 2.4 |
| Large, put away and back, on a half of the screen, full screen, at 150 %, closed in the middle of a film | Right each time. Closed after 0.2 seconds, without a crash |
| HDR10, HDR10+, HLG and Dolby Vision 8.1, in HEVC and AV1, on the ordinary screen | In ordinary colours. Skin, sky, grass and greys look like those of the card without HDR, and pure colours are a little softer. Dolby Vision 5 was converted by the server |
| HDR10 with the screen left out | The surface has 10 bits for each colour, and says that it is HDR10 (PQ, BT.2020, 1000 nits) |
| A channel, 50 seconds back and live again, and the playback information | Works |
| From OK to a picture | 0.2 to 0.6 seconds, and 1.3 for the first film after the start |
| Jumps | 0.1 to 0.4 seconds |
| Pulling out one of two sound cards, then the other, and putting one in again | It goes over to the second without a word. Then a message comes, and the film goes on. The sound is back within a few seconds |
| Another output chosen in Windows | Sound from there after 40 ms |
| The media keys, and what other programs learn of a song and a film | Title, artist, album, picture and place are there. Play, pause, jump and next arrive once. Nothing is left after the app has ended, or was killed |
| Start until the first page | 340 to 500 ms. When it waited for mpv, 755 to 1395 |
| The zip in a folder with spaces and an umlaut, started from a folder of false libraries that was also in `PATH` | It plays, with nothing but its own libraries |

A round in a virtual Windows 11 (Enterprise, build 26100) followed on 25 December 2026, with a mouse and a keyboard that Windows took for real ones. It has no graphics chip either, and one screen of 1920 × 1080.

| Check | Result |
| --- | --- |
| The mouse over pages, menus and films, with the wheel, two clicks, the right and the side button, and at the edges and the title of the window. In the window and in full screen, at 100 and 150 % | Each press arrives once, and where it should |
| Typing with an English, a German and a French keyboard, with accents and pasting | Right |
| Play/Pause on the keyboard during a film | With the app in front, 12 of 26 presses did what they should: the others counted twice. Since that was mended 38 of 38 did, and 8 of 8 with another window in front. Held down, it counts once |
| The other media keys, and starting a film with one | Once each. The film goes on |
| The panel of Windows for what plays | Title, picture and place are right. Pause, play and jumps work, and nothing is left after the film |
| Signing in, a wrong password, the browser, two people, a PIN, and every kind of page | Right |
| SDR, HDR10, HLG, Dolby Vision 8.1 and AV1 on the ordinary screen | SDR is exact. The cards in HDR look like each other, with white at 176 to 178 of 255 |
| Subtitles as text, ASS and PGS, in the window and in full screen. Another sound track | Right |
| A channel, and a recording that is still running, from its beginning up to live | Right |
| The first film with the window put away or made large | Picture and menus are there once the window is back |
| Closing in the middle of a film, 20 times | No crash. The place of the film and of the window are kept |
| Two screens, both at 100 %: a film taken along to the second, full screen on each, and the second one gone in the middle | The film goes on in sight, and the window is as large as before |
| https from a server with a certificate from someone at home | Refused as long as Windows does not know who gave it out, then it plays. A film is refused again once that is taken back, also while the app is open |
| The title bar with the light and the dark theme, with and without an accent colour | In the colour of the page |
| All tests of the client, and `test/players` | 3398 passed and 27 failed, through the time zone of the machine, how Windows writes paths, and what only other systems have. No fault of the app was behind them, and the 27 pass or are left out since. All 33 promises of the player were kept |

A second round in the same Windows 11, on the same day, was about getting the app onto a computer and what is around it.

| Check | Result |
| --- | --- |
| The installer, by someone without the rights of an administrator whose name has an umlaut and a space | No question for an administrator. Two presses, and the app starts from the start menu |
| A newer version over one that is closed, and over one that plays a film | Old files are gone. For the open one Setup has one page more, on which it closes the app. The place of the film is kept, and the new one opens in front, signed in |
| Removing it during a film | With No the film goes on. Removed together with its settings, nothing of ours is left. With those kept, everybody is signed in once it is installed again |
| The zip, in a folder with a space and an umlaut, and in one that may only be read | Runs, and writes nothing there |
| What Edge and Windows say about a file that nobody knows, with a small program made for this rather than ours | Edge wants two confirmations for an installer and none for a zip. Windows asks once ("Windows protected your PC"), for what is in the zip only the first time |
| Signing out, twice in a film and once without | The app is gone after 0.9 seconds. The place is right to a tenth of a second |
| Shutting down in a film | 10 seconds in all, and the app holds up nothing. The place is kept |
| Pulling the plug in a film | The server has a place 5 seconds earlier, because it is told one every 10. Sign-ins and settings are whole |
| Sleep, by hibernating, in a film | The film waits at its place in the same window. Its picture was missing until Play, and is there since that was mended |
| Another scale (100, 125, 150 and 175 %) and another size of the screen during a film, in the window and in full screen | Right, and the window has its old place again after it |
| Two screens at 100 and 150 %: a window dragged over and back three times, and the second screen gone, also with the film over all of it | The same size each time. It is in sight on the first screen then |
| A pretended newer version | Home offers it, and the button opens its page in the browser |
| Searching for servers with two network cards, where Windows likes the other one best | None of 3 searches found any, and all 3 did since that was mended. Windows asked nothing about its firewall and made no rule, and an answer comes in even with a rule against the app |
| The driver of the screen started anew, in a film, on a page, in full screen, put away, and behind another window | The window was dead for good. Since that was mended the app is back at the same place a few seconds later, with the film paused. Closed meanwhile, it stays closed |
| A film, the runner told that the chip was gone, and during the wait the window put away and brought back, or word from Windows that the PC has woken up | The film was gone, 3 times of 3. Since that was mended it is there, 3 times of 3 |
| The runner told so again and again, as soon as the film was back | Each of the six copies had the film again. Since that was mended the fourth one opens without it |
| Word of a sleep, and of waking up 0.6 seconds later, with a server that hears of the stop after 2.5 | The film has its picture back once the server has answered |
| Previous on the keyboard in the middle of a film | Nothing came of it. Since that was mended the film goes to its start. In an album each press of Next and Previous counts once |

Not yet checked on Windows: everything of the last three tables on a real PC, and above all HDR on a screen that has it, 4K, what the graphics chip decodes, pictures left out, the load of processor and graphics chip, a screen on another graphics chip, a stream or recording of the window by other programs, and a driver of a real graphics chip that is updated or crashes; ordinary sleep, which the virtual one does not wake up from; a precise touchpad; an input method; the warnings of Windows and Edge about our own files, and those of other browsers.

Not yet checked on Windows 11 alone: its other ways to arrange windows, the round corners of a window, which it leaves out without a graphics chip, and Smart App Control, which the installer meets too. Switched on in the virtual one, that let everything through.

## Releases

A tag such as `v0.2.0` makes GitHub build everything that people install, out of what is public and nothing else (`.github/workflows/release.yml`). The files wait in a draft that only the owner of the project sees. They are tried on real devices first, and publishing the draft is a step of its own. Started by hand, the same job builds everything and makes no draft, which shows that a release would work.

- **On Linux** `tool/release.sh` makes the packages for Samsung TVs, Linux and Android TV. It also compares what is inside with a list, and stops when something is missing or new, or names the machine it was built on. It does the same on any PC.
- **The Mac app** is built on a Mac there, and **the Windows app** on Windows, with a player that was built on Linux before.
- **The app for iPhones and iPads** is built on a Mac there as well, without a signature. What is inside is compared with a list in the same way.
- **Every file is there twice**, with its version in the name and without. The second one keeps its address, `/releases/latest/download/everyfin.apk`, so somebody types it on a TV only once. GitHub leads there to the newest release that is not marked as a pre-release.
- **`newest.json` describes the release**, for copies of the app that look for a new version: which one it is, what is new in it, and the size and SHA-256 of every file. What is new comes from `docs/news.md` and is on the page of the release as well. Whoever puts another file into a draft makes `newest.json` anew with `tool/describe_release.py`, because the app installs nothing that it does not describe.
- **Devices do not ask GitHub's API.** It answers sixty questions an hour for each address without a sign-in, whichever app or device in the house asks them. A file of a release has no such limit, and says in one answer what the app needs to know. GitHub leads to it from an address that stays the same.
- **The key for Android** is a secret of the environment `release`, which lets in only `main` and version tags. Pull requests never see it.

### New versions

The rules are in `core` (`NewVersions`): which version is newer, when to ask, when to say so, and what has to be right about a file. What is asked is behind one adapter (`GithubReleases`), and what a device can do about a new version behind another: Android installs it, computers open its page, and the others only tell (`VersionWay`).

- **It costs nothing at the start.** Before the home screen has stood for four seconds, nothing is read, made or asked. Then the app looks into its settings whether an installation was under way. It finds out what the device can do and asks its question after fifteen: 16 s after the first picture in three cold starts of an emulator.
- **The question is the same from everybody.** The adapter leads its own line and closes it, so nothing of the servers gets in. GitHub's answers bring cookies, which it does not keep. It follows where GitHub leads only over `https`.
- **The address of a file is put together by the app** out of the version, and not read from the answer. Whoever could change the answer could still name only files of this project, and those have to have the signature of the copy that runs.
- **A release that turns out to be bad can be withdrawn**: mark it as a pre-release on GitHub, or delete it. Then `releases/latest` leads to the one before it. A device keeps what it has read for a day, so it asks once more right before it fetches a file. Whoever has the bad one already gets out of it only with a newer one, because Android puts no older version over a newer one.
- **An app may install others only after its owner has allowed it**, on a page of the settings that each kind of Android has elsewhere. Android 11 ends the app the moment somebody turns it on there, as its code says and an emulator shows. So what somebody wanted is written down before the page opens, and holds for ten minutes.
- **What a system says about the end is not certain.** It ends the app when it installs the new one, and says nothing when somebody leaves its question open. So after five minutes without a word it counts as a no.
- **An app that is not in front may not open itself** from Android 10 on. The app tries, because older ones let it, and says beforehand what to do.
- **Where this has run:** emulators with Android 7.1, 9 and 11, and a TV with 16, from an older copy to a newer one with the same signature, and with somebody signed in who still was afterwards. The first three asked once more, the last did not. The first two opened the app again.

## Getting it on the TV

The app's ID is `org.everyfin`. It is permanent: a different ID is a different app, and everyone would have to sign in again.

Sideloading comes first. It needs Developer Mode on the TV, and two certificates in the package: one says who made it (author), the other that it may be handed out (distributor).

| TVs | Certificate | How we know |
| --- | --- | --- |
| Tizen 6.0, 2021 | The free ones for Tizen developers, without a Samsung account | The Frame accepts them |
| Tizen 7 and later, 2023 on | From Samsung, for whoever signs in with a Samsung account, and with the ID of the TV in it | [Apps2Samsung](https://github.com/Apps2Samsung/Apps2Samsung) asks for it from 7.0 on. Samsung's Tizen 10 emulator refused all five free kinds, because it trusts only Samsung's own to hand out apps. No TV was tried |

- **The author key must be backed up.** With a different key the TV refuses updates, and reinstalling loses the app's data. That goes for the certificate that Apps2Samsung makes for a newer TV as well.
- **A large update of the TV can remove the app.** Others [say so](https://github.com/RitwickVerma/TizenAmbilight#compatibility) of the one from Tizen 9 to 10, so that one comes first and then the app.
- **Our free author certificate ends on 1 January 2027.** The Frame took a distributor certificate that ended in 2022, so it does not seem to look at the date; try an update after that day before anyone relies on it. What Apps2Samsung signs anew does not depend on it.
- **Whether the package runs on anything newer than Tizen 6.0 is not proven.** Every library and function that it needs is in Samsung's Tizen 10 image, which is not made for the processor of a TV. Install it on one with that certificate, and go through the pages, a film, a channel, a running recording and the digits of the key 123.

The Samsung store comes later. According to the `flutter-tizen` guide, distributing outside the United States needs a partner account, and review may take more than four weeks.

An LG TV takes a package in [Developer Mode](https://webostv.developer.lge.com/develop/getting-started/developer-mode-app), which needs an account at LG. The package has no certificate, so nothing has to be kept. But the mode ends [after 1000 hours](https://www.webosbrew.org/devmode/) unless somebody extends it, and takes every app that came that way with it. So it is for trying the app. Whoever only wants to use it needs LG's store.

On Android TV a file from GitHub comes first, too. Android installs the next version over the last one only when both are signed with the same key, and nobody can make that key again. So it lies outside of this repository, with a copy somewhere safe, and `ANDROID_KEYS` says where. GitHub has another copy for its releases. This makes one: `keytool -genkeypair -keystore everyfin.p12 -alias everyfin -keyalg RSA -keysize 4096 -validity 20000`. What `key.properties` beside it has to say is in `tool/build_android.sh`.

## Licence

Mozilla Public License 2.0. Changes to these files stay open, and it may go into every app store. Nothing is copied from other clients.
