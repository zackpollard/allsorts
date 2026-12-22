# Requirements for every client

What each client has to do, whatever it is written in. A client is not finished until every check here passes on a real device of its kind. Rules that can be written as data are in `conformance/` as well.

If a device cannot do something the usual way, the client finds another way. "This device does not support it" is not an accepted result for anything on this page.

## Live TV

### LTV-1: go to a channel by typing its number

Works while watching live TV, in the guide and in the channel list, on every device with number keys.

- A small box shows the number typed so far, with the name and logo of the channel it matches.
- It goes to the channel about 2 seconds after the last digit. It goes at once on OK, or when no longer number can match.
- Back cancels. An unknown number says so, and the channel stays.
- Numbers with a part after the point, such as 10.1, can be reached. Leading zeros do not matter.
- Over a video it changes the channel. In the guide and the list it moves to that channel.

**Check:** with channels 1, 10, 10.1 and 10.2, reach each of them from all three places. Type a number that does not exist. Cancel halfway.

### LTV-2: watch a recording while it is still being made

- It starts at the **beginning** of the recording, not at live.
- It can be opened from the recordings, from the programme in the guide, and from the channel that is showing it. A programme that is being recorded offers both "from the start" and "live".
- The time line covers the whole programme and marks how much has been recorded, which keeps growing.
- Pausing, skipping and scrubbing work anywhere in the recorded part, in both directions.
- Scrubbing to the end of that part, or choosing "go to live", shows what is being broadcast now.
- If the recording ends meanwhile, the video plays on to its end.
- Leaving early does not mark it as watched.

**Check:** start a recording, wait two minutes, then open it. It begins at 0:00. Scrub to the middle, back to the start, and to live. Pause for a minute and carry on. Watch past the moment the recording ends. Leave another one early and see that it is still unwatched.

### LTV-3: pause and rewind a channel

- Pausing, skipping and scrubbing work back to the moment the channel was opened.
- "Go to live" is always offered when the picture is behind.
- The time line shows the programme that belongs to the picture, also after rewinding into the one before.

**Check:** open a channel, wait two minutes, rewind to the start, scrub forward, then go to live. Pause for a minute and carry on.

### How to rewind where the player cannot

Some players cannot move around in a stream that is still growing. The platform reports whether its player can. If not, the client opens the stream again at the wanted point. The viewer sees the same time line and the same buttons either way.

## People

### PPL-1: switch between people

- Several people can be signed in on one device. Switching takes a few presses, from a place that is always visible.
- With one person signed in, "Who's watching?" is never shown and the app opens on the home screen.
- A PIN is optional for each person. With a PIN, nobody gets in as that person without it, also not by signing in again without a password, or by removing them first. Someone the server has signed out can be removed without it.

**Check:** start the app with one person, and with three. Switch with and without a PIN, and during a video.

### PPL-2: people the server has signed out

- They stay on the list with their name, picture and PIN, marked as signed out. Nobody else is affected.
- Choosing them goes straight to signing in, with them at the top. A password or a code lets them in without their PIN, which stays as it was.
- Someone who forgot their password can have the server write down a PIN and enter it here. That PIN is their password from then on.

**Check:** end someone's sign-in in the dashboard of the server while they are using the client. Sign in again and look at their PIN.

### PPL-3: a server that does not answer, or has moved

- While the server cannot be reached, the client tries again by itself every few seconds. Switching to another person stays possible.
- "Find the server" looks for it on the network. When the same server answers at another address, the client asks before it uses that address, because anything on the network can claim to be it. The new address then counts for everyone on that server.
- An address can also be entered. One that belongs to a different server is refused, with its name.

**Check:** stop the server, start the client, then start the server and touch nothing. Give the server another address, start the client and choose "Find the server".

### PPL-4: people with an age limit

- Nothing above their limit shows up anywhere: not in lists, rows, search, genres, people, collections, similar titles or the screensaver.
- The server does the filtering, and mostly knows the person from their sign-in. The request for suggestions (`/Items/Suggestions`) is an exception: without a `userId` it answers with everything. A client that uses it always sends one.

**Check:** sign in as someone with a limit and look for a title above it by name, by genre, by one of its actors and in a collection that holds it.

## Getting around

### NAV-1: every library can be reached

- The top bar scrolls when there are more libraries than fit. The chosen one is always fully visible.

**Check:** with 14 libraries, move to the last one and back.

### NAV-2: the home screen someone chose

- Shows the rows they chose, in their order. The choice is kept on the server, so it is the same in every client and in the official apps. Libraries they left out of the rows stay out, and hidden ones are gone from everywhere but the settings and the search.
- Rows with nothing in them are not shown. A row that could not load leaves the others alone.
- When something changes, only the rows it belongs in load again. Every row and the page stay where they were, with the highlight on the same title.
- Nothing on a page reloads while a video plays over it. It catches up afterwards.

**Check:** change the rows in the web client and open the app. Stand on the tenth title of the third row, mark a film as watched in the web client, and see that the highlight does not move. Finish an episode, and see the next one in "Next up".

### NAV-3: the highlight is always somewhere

- There is always something highlighted, also while a page loads, when it is empty, and when loading failed. Coming back to a page puts it on what was opened from there.
- Whatever failed to load says why, and OK tries again. Rows try again by themselves while the server cannot be reached.

**Check:** open an empty library, one with filters that match nothing, and one while the server is off. Turn the server on again. In each case go down, up and back.

### NAV-4: the search

- Looks for everything at once, in a row for each kind. Of a programme on TV only the next showing is listed.
- From a library it first looks in that library, and "Everywhere" is one step away with the same words.
- Before anything is typed it offers earlier searches, which stay on the device and belong to the person, and some titles.

**Check:** search for part of a title from a library that does not have it, then everywhere. Switch to someone else and see that the earlier searches are theirs.

## Titles and lists

### TTL-1: choose before playing

- A film or episode with several versions, audio tracks or subtitles offers them on its page. What nobody chose is left to the server, which knows the languages of the person.
- Each version has tracks and a resume point of its own. Choosing another one forgets the tracks that were chosen, and "Resume" goes on where that version was left.
- The page starts with the version that was watched last.

**Check:** take a film in two versions with several tracks each. Choose a track, then the other version, and play. Leave it halfway, open the page again, and see that both the version and the place are right.

### TTL-2: the menu of a title

- Holding OK on a title opens its menu, wherever that title is shown. It opens at once and fills up when the server has said what is allowed.
- It only offers what this person may do with this kind of title. When the server refuses all the same, the client says so and nothing on the screen changes.
- After a change every page and row shows it, also those further back, and the highlight stays where it was. When the title itself is gone, the highlight goes to the one after it.

**Check:** hold OK on a film, a series, an episode, a person and a playlist, as an administrator and as someone who may only watch. Mark something as watched from a row and go back to the home screen.

### TTL-3: deleting

- Asks first, with the name of what goes and how many files that is. The highlight starts on "Keep".
- The server deletes every version of a film together, so the question says so.
- The page of what was deleted closes by itself.

**Check:** delete a film with two versions from its own page. Press OK twice without looking and see that it is still there.

### TTL-4: episodes that are not there

- Missing episodes are marked, with the day they come out when that is still to come. They cannot be played, and are skipped when a series plays on.
- A series whose first episodes are missing starts at the first one that is there.

**Check:** open a series with a gap in a season and an episode that has not aired yet. Play the episode before the gap to its end.

### TTL-5: playlists

- Playing starts at the chosen entry and goes on in the order of the list.
- The same title can be in a list more than once. Moving or removing one of them leaves the others alone. The server cannot tell them apart, so the client writes the whole list in that case.
- Entries are moved with the arrow keys. Back puts the entry where it came from.
- Someone who can see a list but not change it is not offered any changes. Only its maker can share it with people one by one.

**Check:** put a song in a list twice, move the second one to the top and remove the first. Share a private list with one person, let them change it, then take that back.

### TTL-6: collections

- What is in a collection is shown and played in the order of the collection. When there are several kinds of titles, each has a row of its own.

**Check:** give a collection an order of its own in the web client, with films and a series. Look at it and play it.

### TTL-7: long lists

- A list of 10,000 titles opens as fast as one of a hundred, and holding a key moves through it without waiting for pictures.
- The letters beside a list are reached with right from its last column. They follow the name without "The", as the server sorts it. Choosing the same letter again shows everything.
- A random order stays the same while scrolling and while going to a title and back. "Play all" plays the order on the screen.
- The order and the filters of each library are remembered. The order is shared with the official apps. A filter that is on is always visible, and an empty list offers to clear it.
- Choices such as genres and years come from what is in the list. The server only knows the years and age ratings of one library at a time, so a list across libraries asks each of them.

**Check:** sort a large library at random, go down fifty rows, open a title and go back. Sort by rating, leave the app and open it again. On the page of a studio, filter by year.

## Around the titles

### ENV-1: the screensaver

- Starts after a few minutes without a key press, with pictures from the library or a clock. It can be turned off.
- Nothing stays in the same place for long, so that no part of the screen burns in.
- Stays away while a video or a slideshow is running, and comes when the video is paused.
- Any key ends it and does nothing else. The keys for playing and pausing also do their work when something is playing.
- Shows only pictures suitable for all ages unless someone chooses otherwise, because anyone may be in the room.
- Does not keep the screensaver of the device itself away. Only a running video does.

**Check:** set it to one minute. Wait on the home screen, on a paused film, during a film and during music. End it with an arrow, and see that the highlight has not moved. Leave it on until the device's own takes over.

### ENV-2: theme songs and videos

- Off until someone turns them on. Songs and videos are separate choices.
- A theme starts softly a moment after someone stays on the page of a title. It plays once, and goes on while they move between pages of the same title.
- It never plays over what someone chose to play, and makes way for it at once.

**Check:** open a series with a theme, one of its seasons, and go back. Open another title. Start an episode while the theme plays, and a page with a theme while music plays.

### ENV-3: language, dates and times

- Follows the language and country of the device until someone chooses for themselves. The choice belongs to the person.
- A text that has not been translated is shown in English, never as a key.
- Numbers of things use the plural forms of the language. Dates, times and numbers are written its way.
- In a language read from right to left the whole layout mirrors, and left and right on the remote follow what is on screen. A video and its time line stay as they are.

**Check:** set the device to a language there are no texts for, and one that is only half translated. Set it to one read from right to left, and move through the home screen, a page of a title, the search and a video.
