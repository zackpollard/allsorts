# Requirements for every client

What each client has to do, whatever it is written in. A client is not finished until every check here passes on a real device of its kind. Rules that can be written as data are in `conformance/` as well.

If a device cannot do something the usual way, the client finds another way. "This device does not support it" is not an accepted result for anything on this page.

## Speed

It has to feel excellent: as quick as it can be made without anything that could make the client less reliable. There are no fixed limits. Times are taken on a real device before and after a change, to know that it helped, and a change that makes one of these moments slower is a fault like any other. Where speed and reliability pull apart, reliability wins: nothing here may show something wrong, hang, or lose someone's place.

### SPD-1: opening the client

- The first thing to see is there as soon as the device can draw, and the home screen follows without waiting for anything it does not show. What only other pages need is loaded later.
- The highlight can be moved as soon as the home screen stands, also while its rows are still loading. Rows that arrive later do not move what someone is looking at.
- The tabs are those from last time until the server has said which libraries there are. What is in a library, and its row on the home screen, wait for that answer, because the server also hands it out to people who may no longer see it. When libraries have come, gone or moved meanwhile, the highlight and the open tab stay on the same one.
- Someone else never sees the tabs of the person before. Whoever signs out leaves none on the device.

**Check:** close the client completely and open it, five times, and note the time to the home screen, to its first row and to its last picture. Do it again with every answer of the server delayed by 200 ms: the time grows by a few answers, not by one for each row. The tabs are there before the first answer. Take a library away from someone, add one and open the client as that person: its tab goes once the server has answered, nothing from it is ever seen, and the remote stays where it was. With the server switched off, the message to try again takes the place of the tabs. Come back to it from another app.

### SPD-2: moving around

- A press shows its effect in the next picture the screen draws. It never waits for the server, for a file, for a picture or for the player.
- A page opens at once with what is known about it already, such as the title and picture of the card that was pressed, and fills up. Going back shows the page as it was left.
- Until the server has told the rest, the name and the facts stand where they stay, and the picture behind them stays too. Nothing is said that a card may have wrong, such as the number of seasons or when a film ends. When it takes long, something turns where the buttons will be, and Back leads away. A press on OK does nothing before there is a button. An episode hands on the logo and the picture of its series. It does not know whether that has a tagline, so there the line for it keeps its room.
- A mark, such as watched or favourite, shows as soon as the server has taken it, without loading the page again first. A refusal leaves the button as it was and says so.
- What a page asks for goes out together, and each part stands as soon as it is known. The slowest answer, such as similar titles, holds nothing else up, and a part that arrives later does not move what stands already.
- What is loaded again behind the screen and says the same as before leaves the screen alone: nothing is drawn again for it.
- While a film plays and nothing lies over its picture, the client draws nothing. Each page it draws there is one more for the device to put over the film.
- After a video, only the rows that show it and those about what someone is watching are loaded again. A song that is over makes nothing load again.
- Holding an arrow runs through rows, lists and the guide evenly, also the first time and while pictures load. The picture of a card that has been seen is there at once the next time.
- A card keeps its shape from the first moment on: it is a plain surface until its picture is there. A newer picture of the same title takes the place of the older one without a gap, and the picture of one title never stands over the name of another.
- In a long list, the titles before and after those in sight are there before the remote gets to them. When they cannot be had, nothing is said about it until someone gets there.
- Whoever comes back to one of the last three libraries finds its titles there at once, from the top. What was watched, added or deleted meanwhile shows with the first answer of the server. A library in a random order is shuffled again, and one whose order or filters were changed meanwhile starts anew, as does one left more than a thousand titles down.

**Check:** hold right in a long row and down in a library with thousands of titles, and count the pictures the screen missed. Open a film, go back, and open it again. Do the same with every answer delayed by 200 ms: nothing takes longer to react, only to fill up. Holding down in the library, no card is empty, and none is a hole in the row on a slow line either. Go back to the home screen, mark a film as watched on a phone and return to the library: its titles are there with the tab, and the mark follows. Open films, series, seasons, people and collections from the home screen, from a library and from a row of another page, and a series from the menu of its episode, with and without a tagline and with a short story: the name is there at once and does not move. Mark a film and a series as watched and as a favourite there: the button changes with the first answer and never changes back. With an answer that takes 3 seconds, something turns after half a second. With the server switched off, the message to try again takes the place of the page, and the page comes by itself when the server is back. Open a series: its title, its Play button and the episodes of the season it is at are there after two answers, also when the similar titles take seconds.

### SPD-3: starting something

- Between OK and the first picture there is nothing that could have been done before, or at the same time as something else. The screen answers the press at once.
- The next episode, the next channel and a jump in a film count as starting something as well.
- The next channel waits until the server has the tuner of the last one back, and for nothing the server does after that, such as deleting files. The place in a film is noted before the server ends its conversion, so the page behind it is right at once.
- What is prepared before someone asks for it costs the server next to nothing, holds no tuner and starts no conversion, and is thrown away when it no longer fits.
- Someone who has stayed on the page of a film or an episode for a moment, or to whom the next episode is offered, waits for no answer of the server any more. Changing the version or a track, marking the title as watched, watching some of it on another device or choosing another quality between the two counts all the same.

**Check:** note the time from OK to the first picture for a film, for one that is continued in the middle, for the next episode, for a channel and for the change to another. Do it again with every answer delayed by 200 ms: from a page that has been open for two seconds, a film starts later only by what the video itself is delayed. Then stay on the page of a film for a few seconds, choose another sound and press Play at once: it plays with that one. Watch some of it on a phone and stop, wait until the page shows the new place, and press Resume: it goes on there. The server shows no conversion and nothing playing while a page is only open. Change channels and look at the log of the server: it hears of the next one about half a second after the last one was left. Do it with a tuner that allows one stream, also passing over some channels: none is refused in the end.

## Live TV

### LTV-1: go to a channel by typing its number

Works while watching live TV, in the guide and in the channel list, on every device with number keys.

- A small box shows the number typed so far, with the name and logo of the channel it matches.
- It goes to the channel about 2 seconds after the last digit. It goes at once on OK, or when no longer number can match.
- Back cancels. An unknown number says so, and the channel stays, also when more digits follow at once. Whoever begins again a second later types another number.
- Numbers with a part after the point, such as 10.1, can be reached. Leading zeros do not matter. After "10." all channels below 10 are there to choose from, and the first one is where it goes by itself.
- Over a video it changes the channel. In the guide and the list it moves to that channel, also from the buttons above them.
- Without an answer from the server the box goes by the numbers it had. If it has none, it says that the server cannot be reached.
- Not every remote has digits. A button in the guide and over the video opens the same box with keys on the screen.
- For fingers there is a sheet with large digits, see PHN-22.

**Check:** with channels 1, 10, 10.1 and 10.2, reach each of them from all three places. Type a number that does not exist, such as 777 where there is a 7 and a 70: the channel stays. Cancel halfway. Reach one of them with the arrows and OK alone.

### LTV-2: watch a recording while it is still being made

- It starts at the **beginning** of the recording, not at live.
- It can be opened from the recordings, from the programme in the guide, and from the channel that is showing it. A programme that is being recorded offers both "from the start" and "live".
- A programme that has a recording planned counts as being recorded as soon as it is on. The server never says when a recording begins, and lists it only some seconds later. Until then the client keeps asking for up to 10 seconds. After that it says that this is live, and plays it live.
- A film that was recorded before gets the new recording as another version of it. The server leaves that version out of its list of running recordings, and gives it no date. The client finds it by its timer, and it behaves like any other.
- The time line covers the whole programme and marks how much has been recorded, which keeps growing. Right after opening, the server is still handing over what it recorded before, for up to half a minute. The line has its full length from the start all the same.
- A player that refuses to go to the beginning is asked once more. If that does not work either, the client says so, because the video then plays from somewhere near live. The same goes for a place that someone left the recording at.
- "Go to live" gets there during that half minute too. It goes as far as it can at once, and on to live when the rest is there.
- Pausing, skipping and scrubbing work anywhere in the recorded part, in both directions. A video that was paused while it opened, or paused and then opened again in another quality, goes on from where someone skipped to, and the clock shows that place until it plays there.
- Scrubbing to the end of that part, or choosing "go to live", shows what is being broadcast now.
- A player needs some of the video ahead of it, so a jump ends a few seconds before the end of what there is. The clock and the mark show that place at once, and never one further on that they then fall back from. When more has come by then than was certain, the jump ends that much closer to live, and they move on with it. Someone who is closer to the end already stays there.
- In the first seconds of a channel there is no closer place yet. Then the picture stays where it is, and the clock says so.
- A player looks every few seconds for what is new, and refuses to go to what it does not know yet. It is asked again until it gets there, for up to 8 seconds. Someone who wants to go elsewhere meanwhile gets there and stays there, also right after opening. If it never works, the clock shows where the picture really is.
- If the recording ends meanwhile, the video plays on to its end. Skipping past the end then ends it, as in a film.
- Under a finger the same line can be pulled from the beginning to live, and says in words how far behind that is. Someone who is behind when the programme ends stays where they are, and what was the way to live is gone (PHN-18).
- Leaving early does not mark it as watched. Playing on to its end does.

**Check:** start a recording, wait two minutes, then open it. It begins at 0:00. Scrub to the middle, back to the start, and to live, where the clock goes on from what the mark said. Pause for a minute and carry on. Pause, choose another quality, skip ahead three times and carry on: the clock counts every skip, and the picture goes on from there. Watch past the moment the recording ends. Leave another one early and see that it is still unwatched. Record the same film once more, and open that one from the start as well.

### LTV-3: pause and rewind a channel

- Pausing, skipping and scrubbing work back to the moment the channel was opened.
- "Go to live" is always offered when the picture is behind.
- When the picture is behind, the end of the time line says how far, like "-0:24", and so it does for the mark while scrubbing. At live it says when the programme ends. A running recording says "Live" there instead.
- The time line shows the programme that belongs to the picture, also after rewinding into the one before.
- Under a finger it says in words how far behind the picture is, like "10 min behind live". "Go to live" stands on the picture as a white button for 8 seconds, and after that whenever the controls are there. Pulled beyond live, the line stays at it.

**Check:** open a channel, wait two minutes, rewind to the start and see how far behind live that is, scrub forward, then go to live. Pause for a minute and carry on. Open another one, and after about ten seconds go to the start and then to live: the clock goes on from where it says it is.

### LTV-4: from channel to channel

- OK shows what is on and what comes next, with the buttons. It does not pause. A second OK on the time line does.
- Up and down open the list of channels with what is on each of them, starting at this one. At a desk they are for how loud it is (DSK-8), and the list has its button.
- The channel keys show the next channel at once, with its name and programme. Several presses in a row open only the last one.
- One button leads back to the channel before, and then forth again.
- The guide opens over the video, which plays on. It goes away when a channel is chosen in it, and so does everything else that is open over the video, wherever the channel was chosen.
- What was chosen last is what plays. An answer that comes late changes nothing, and neither does one that comes after someone has left.
- All of this works while a channel is still opening, and after one could not be opened.
- A channel may take more than a minute to open. Its name and programme are on the screen meanwhile.
- The server has the tuner back as soon as someone leaves a channel. Most servers have only a few. It can need several seconds for that, so a channel that is refused meanwhile is asked for again as soon as one is really over.
- A provider that allows one connection may take seconds to notice that the last one is over, and the server then has nothing to play. The client finds that out at once, whatever the player says, and tries three times the same way before it has the channel converted.
- A channel that was still opening goes back as well, however long the server takes for it. After three minutes the client says that it does not work, but it never hangs up on that request, not even when someone leaves, changes the channel or the person, or signs out: only the answer says what to give back, and without it the channel stays open for hours. None of this keeps the next channel waiting.
- The server converts a channel once, however many parts of the client ask for it. While it opens they ask one after another, so that nothing is converted for someone who has left meanwhile.
- After an hour of pause the tuner goes back as well. Carrying on opens the channel again.
- Leaving a channel that is being recorded leaves the recording alone, also when someone leaves the whole app. The server counts a viewer twice who closes the web socket before it has dealt with the last report, which takes it about two seconds, and then takes the stream away from the recording. So the report goes first, and the socket is closed when it has been answered, or after 3 seconds. Closing the app waits for the same, so it can take that long.

**Check:** with two tuners, go up five channels quickly, then back to the first. Leave a channel before its picture is there, once also one that another device is watching and leaves afterwards, and see on the server that no tuner is taken. Leave one that is being recorded a second after choosing it: a minute later the recording is still growing, and nothing is being converted. Do the same with a channel that the server examines for more than three minutes, once after it says that it does not work, and once by going to another person at once. Choose a channel that does not work, and go on from there with the channel keys. Go through five channels of a provider that allows one connection: each plays within 15 seconds. While a channel plays, see on the server that one `ffmpeg` runs for it. Leave the app on a channel that is being recorded, and see on the server that the recording keeps growing.

### LTV-5: the guide

- Going up and down stays at the same time, also past programmes of any length.
- OK on something that is on watches it. On something that comes later it opens its page.
- A finger opens a sheet for either of them first (PHN-21): a box is small under one, and watching the wrong channel costs a tuner.
- What is being recorded asks whether to start at the beginning or live.
- The play key goes to the highlighted channel, also over a channel that is on, and from the list of channels too. On the channel that is on already it pauses, and carries on.
- It stays quick with hundreds of channels: only what is on the screen, and a little around it, is asked for.
- On a TV it shows two and a half hours. At a desk it shows as much time as fits, in half hours that are wide enough for a name of about 18 letters, so a larger window or a lower zoom level shows more.
- Channels without a guide can be watched like all others.
- Someone who comes back from a channel finds the highlight on it.
- Everything goes by the clock of the server, see ENV-4.

**Check:** with 200 channels, hold down for five seconds, and right until tomorrow. Go down from a short programme past a long one, and see that the time stays. Do it again on the days when the clocks change. On a computer, make the window wide and narrow, and go through the zoom levels: names can be read at each of them.

### LTV-6: recording

- One press on the page of a programme, in its menu, in the guide's menu or over the video records it. A second press takes that back.
- The series can be recorded too. Its rule says which episodes, on which channels, how many to keep, and how much to add before and after.
- Stopping something that is being recorded asks first, and says that what is there is kept.
- Everything on the screen follows at once, also when it was changed in another app.
- Someone who may not record sees what is recorded, but no buttons for it.

**Check:** record one programme and one series, and see both in the schedule. Take one back in the web app, and see it go from the guide on the TV. Do it all as someone without the right to record.

### LTV-7: see why a channel stops

- The playback information of a channel or a running recording shows what it shows of every video, see PLY-15, and between the two how far the picture is behind live.
- "Behind live" goes from the picture to the newest there is on the server. For a healthy channel it stays the same. It shrinks when the channel reaches the server too slowly. When only the way from the server to the device is too slow, the buffer shrinks alone.
- The newest there is on the server is the end of the last piece in its list, plus the time since that piece came. A piece came when it was due, as long after the one before as it is itself, unless the list shows otherwise. The list is read every 2 seconds.
- The server never shortens that list. Reading all of it every 2 seconds takes more than 1 Mbps after three hours, from the very line that is looked at. So the client reads only what is new, with a `Range` from its last entry on, out of the file behind the list. For the piece `hls/<id>/<id>7.ts` that is `hls/<id>/<id>.m3u8`. It reads all of the list only where that does not work, or where the answer does not begin with that entry.
- A channel lags when its list has grown by a whole piece less than the clock went on, over about the last 30 seconds. Then only what is in the list counts, so "Behind live" goes down to nothing together with the buffer. Some channels bring several pieces at once and then none for a while. They lag only when they lack more than that, or more than 10 seconds.
- The server only guesses the bitrate of a channel. The client learns the size of each new piece by asking for its first byte, and shows the real bitrate of the last half minute instead.

**Check:** open the information on a channel, pause for 15 seconds, and carry on for a minute: "Behind live" stays the same to within a second. Slow the channel down to a quarter on its way to the server: "Behind live" and the buffer both shrink, down to nothing when the picture stops. Put that right, and slow down the device instead: only the buffer shrinks, until the picture stops. Jump back, and see a gap instead of a leap.

### How to rewind where the player cannot

Some players cannot move around in a stream that is still growing. The platform reports whether its player can. If not, the client opens the stream again at the wanted point. The viewer sees the same time line and the same buttons either way.

## Playing videos

### PLY-1: moving through a video

- Left and right move a mark along the time line first, with its picture and time. The video goes there when the hand rests for a moment, or at once on OK. That moment is shorter for a file that is played as it is, because one that is converted starts anew with every jump. Back puts the mark back where the video is.
- Holding the key goes faster and faster, so that any place in a long film is a few seconds away. A short video never rushes by.
- The mark stops a little before the end, because the end itself starts the next video.
- Pause and play count at any time, also while the video is still on its way to another place. Players that refuse them then are told once they have got there.
- A jump back never ends later than the place it was made for by more than two seconds, so pressing it again and again always gets further back. Some videos can only start every ten seconds, and there it goes a little further back. The same goes for a video that is resumed: a few seconds are seen again, and none are missed.
- The channel keys go to the next chapter and back to the start of this one, then to the one before. The mark shows the name of the chapter, and quick presses together are one jump.
- The length of one press is the setting the person has in every app (`skipBackLength` and `skipForwardLength`).
- Someone who wants to can have a video start 5, 10 or 30 seconds before the place it was left at. The page still shows the exact place. This is not for music, for a chosen chapter, or for a group.
- The picture comes from the preview images of the server, or from the chapter when it has none. The next ones are fetched ahead, and until they are here the last one stays, rather than an empty box.
- The keys for play, pause, stop, next and previous work whatever is in front of the video, such as a menu. Holding one down counts once.
- Someone who comes back to the app sees that the video is paused, and where.
- However long the player takes over something, every key works meanwhile and what turns goes on turning. Back leaves the video at once. The next one waits until the player has let go of the last one, which nearly always takes less than a second, and for 40 seconds at the most. It says that it loads, and can be left as well.
- A jump takes as long as the player needs for it, also in a video whose quality has changed on the way.

**Check:** in a film of two hours, go to the middle by holding the key, and then two presses back. Move the mark and press back. Hold the key until the end, and see that nothing else starts. Press channel up three times quickly in a film with chapters. Open a menu and press pause. Leave the app and come back. In a film whose sound is converted, press back five times, waiting for the picture each time, and see that each press gets further back. On a line hardly faster than the video, jump far ahead in a transport stream, and pause, open a menu and leave while the picture is not there yet: nothing stands still. Open another video straight away. In a film that has just changed its quality on a slow line, jump ahead three times and back three times, press Back in the middle of the last one, and open another film: every key is answered within half a second.

### PLY-2: passing over intros, recaps, credits, previews and commercials

- Each kind has a choice of its own: ask, skip or nothing. Asking shows a button for 8 seconds, and with the controls for as long as that part is on. Back takes it away for this part only.
- A part that is skipped by itself is shown to someone who goes back into it. What counts is the place they asked for, because the video may begin a little before that (PLY-1).
- Credits up to the end of a video end it, so that it counts as watched and the next one starts.
- Two parts of the same kind that overlap count as one, because servers can have two detectors that disagree about a second.
- What the server did not find is looked for in the names of the chapters: a chapter of an episode called "Intro", "OP", "Ending" and the like, and in a film only names such as "End credits" that mean nothing else. Only whole names count, and only up to 3 minutes, except for credits at the very end. Such a part is only offered, never skipped by itself.
- Nothing is skipped by itself while people watch together.

**Check:** set intros to skip and credits to ask. Play an episode, go back into its intro, and watch it through. Play an episode without an intro on the server that has a chapter called "Intro".

### PLY-3: the next episode

- It is offered when the credits start. Without credits it is offered 30 to 40 seconds before the end of an episode of at least 10 minutes. Saying no holds until the end of that episode.
- Whoever did not get an offer sees which episode is next for 8 seconds before it starts. The parts of one film, and songs, go on without that. The keys for play and next start it at once, pause makes it wait.
- With "play the next episode by itself" off, it waits until someone asks for it.
- After two and a half hours without a key press, on the remote or on a phone, the client asks whether anyone is still watching, instead of starting another episode. How long that takes can be chosen, also never.
- When the video closes, the page behind it is ready for what comes next. The page of the episode has a button for the next one beside "Play", with the highlight on it, and the play key starts that one too. The list of a season, a row of episodes and the rows of the home screen stand on it. After several in a row it is the one after the last. An episode that was left halfway is the next one itself.
- An episode counts as watched here with less than a tenth of it left, as on the server.
- The page of an episode that was watched before has the same button, but the highlight starts on "Play". Marking something as watched by hand, watching it on another device, and music that ends behind the page move no highlight.
- "Queue" under "More" lists what is lined up whenever that is more than one video: episodes, a playlist, or either of them shuffled. It is the same list as for music (MUS-1). The one that is on is marked and has the highlight, and OK goes to another. OK on the one that is on only closes the list. Holding OK moves it, takes it out, plays it next, or clears the rest. What would open a page is left out, because that would cover the video.

**Check:** play the last minute of an episode with credits, of one without, and of one with playing on turned off. Set asking to the shortest time and touch nothing for that long. Open an episode from its season, watch three in a row, leave the fourth halfway, and press OK without looking. Go back to the season. Mark the one with the highlight as watched, and see that it stays there. Shuffle a playlist of films, open the queue, move the last one up to second place, take one out, and go to another.

### PLY-4: what was chosen goes for the next episode

- The next episode gets the same version, audio and subtitles, found by language and title. Their numbers mean nothing in another file.
- What someone chooses by hand in an episode, or on its page, also goes for the whole series on another day. It is kept for each person, as language, title and format, and wins over what the server would choose. What merely happened to be on is not kept, so an episode without the wished language changes nothing for the ones after it.
- What someone chooses by hand also goes for all that follows until they ask for something else to play: the other films of a playlist, a series they chose nothing for yet, and episodes while nothing is noted (PPL-8). A series they chose something for before keeps that.
- When an episode does not have the wished language and plays in another one, the next that has it goes back to it. That is only for what merely happened to be on. What was chosen by hand stays.
- Turning subtitles off is a choice as well. The server hears it as subtitle number -1. Leaving the number out makes it turn them on again.
- Both follow the settings of the person on the server ("remember audio" and "remember subtitles").
- When a file with subtitles is added or removed, the server renumbers all other tracks of that video. What is on stays on.
- Beside the wished language, which the server keeps for every app, someone can name up to three more for sound and three for subtitles. They are for videos that do not have the first, in that order, and they follow the person (PPL-5). They are offered once there is a first one, and not for "original language".
- Sound in one of them goes before the track the file starts with, even where the person prefers that one. A commentary is only taken when nothing else is left.
- Subtitles go by the same rule of the person as before ("always", "when the audio is in another language", "only forced", "as the file says"), with the whole list in place of one language. With "in another language" the sound that is really heard counts, and nobody gets subtitles in a language they want less than that one.
- What someone picks, what they chose for the series, and what the server remembers of a video that was played before all come first. A channel keeps what the server opens it with.

**Check:** play a series in the second language with subtitles in the third, and let it go on to an episode that has its tracks in another order. Turn the subtitles off and let it go on again. Close the client, open a later episode the next day from "Next up", and see that it starts in the same languages. Do the same with someone else, who chose nothing. Put a film that has only English subtitles before one that has the wished ones in a playlist, turn the subtitles off in the first, and go on: they stay off. Wish for German, then English, then French, and play a film in Japanese and English with subtitles in French. The page says before playing what it will be.

### PLY-5: subtitles

- The client draws text itself, so that size, colour, background, edge and height can be chosen, and the video need not be converted.
- It also draws the pictures of Blu-ray discs (PGS) itself, so that the film is not converted for them and HDR stays. They are where the film puts them, in the colours of the disc and as large as the film is shown, and they fade when the disc has them fade. Pictures from DVDs and from broadcasts are drawn in by the server.
- When controls, a menu or the edge of a zoomed film would cover such a picture, it moves out of the way. A line that is too long for the room beside a menu gets smaller.
- On Android and on a computer the subtitles come out of the film as it plays, so they are there at once in a film of any size. On Android the server is not asked for words and pictures, except in a film with so many subtitles that the client cannot keep all that comes next, and for styled ones only so that all of them can take over (PLY-13). On a computer the picture stands still for a moment as they are turned on, so there the server is asked as well: when it has them within a second they are its own and nothing stands still, and otherwise they come out of the film until it has them. That goes for the words and the styled ones of a film that plays as it is, and on Android for the pictures too. What a player cannot hand out comes from the server, and so do the subtitles of a converted video, those in a file of their own and those of a DVD. A track is only read when somebody has subtitles on, and two languages can be on at once.
- Where they come from the server, the film starts at once, and the subtitles follow when the server has got them out of the file, which takes minutes for a large one. So that they are there in time, the client has the server get them out before somebody turns them on: once a video has run well for 15 seconds, for those who usually read subtitles, by their language or the forced ones, and otherwise when the menu of subtitles is opened. It asks once for each video, and never while the server converts one. Two seconds after somebody has turned subtitles on that the server does not have yet, a quiet line stands where they are going to be. It says what the server does, for how long already, and after 20 seconds that it could draw them in instead. After half a minute it is only there with the controls, and it goes when the subtitles come. As long as they are not there, or when they cannot be had, the menu of subtitles offers to have the server draw them in, for this video. It does not for someone whose videos the server may not convert.
- A file with pictures is read a piece at a time, near the place that is watched. One that is damaged costs the pictures that are broken, never the video.
- Subtitles that bring a look of their own, such as ASS, are shown as the file has them (PLY-13). For those who want all subtitles in their own look they are readable text, and signs that belong at the top stay at the top.
- Italics, bold letters and, in SRT, the colours of the file are kept, because they tell who speaks and from where. A colour too dark to read is made lighter. Whoever chooses a colour gets that one for everything.
- A line that would stay for less than a second after the next one has come goes when that one comes. People who talk at the same time are shown together.
- A second language can be shown together with the first, smaller and above it.
- The timing can be shifted while watching. The shift belongs to this track of this file, and is there again the next time. Pictures can be shifted as well, as long as the client draws them. A second language goes with text only.
- While a menu is open the subtitles move beside it.
- Whoever may manage subtitles on the server can search for them from the video and from the menu of a title. They turn on in the video as soon as the server has them. The results say what decides: made for this very file, which come first, translated by a machine or by AI, forced, for the hard of hearing.

**Check:** play a video with subtitles as SRT, ASS and PGS, and turn on each. Shift the timing, stop, and resume. Show two languages at once. Find new subtitles while watching. Play an SRT file with italics and two colours, then choose yellow. With PGS in a film in HDR the TV keeps showing HDR, and the server does not convert. Jump half an hour ahead, open the controls and a menu, zoom in, and switch from one PGS track to another. Play a film of 30 GB or more that nobody has played with subtitles yet. On Android, and with words on a computer, a line that is due comes within a second, on a computer within three. On Android the server shows no ffmpeg for words and pictures, and nothing stutters as the subtitles are turned on, changed and off again. On a computer nothing stands still the second time. Elsewhere the quiet line comes after two seconds and goes by itself when the subtitles are there. Play another one and let the server draw them in. On a Samsung TV, an iPhone or an LG TV, as somebody with a language for subtitles, play one that is new to the server for a few minutes and turn them on then: they are there at once. While the server converts a video for the same person elsewhere, it is not asked before the subtitles are turned on.

### PLY-6: before and after the film

- What the server wants shown first, such as trailers, comes before a film or episode that starts from the beginning. It does not come when someone resumes, and "previous" does not bring it back. One that cannot be played is passed over.
- A film in several files plays them one after another. Its first file knows how many there are.

**Check:** with an intro set up on the server, play a film from the start, skip the intro, and press "previous". Resume it. Play a film in two files through the end of the first.

### PLY-7: a connection that is not good enough

- When the picture stands still for 15 seconds, the video goes on at a lower quality from the same place, and the client says so. It also does when a line that is a little too slow stops the picture for the third time within five minutes, and then after 3 seconds. Such a line brings something in with every second, and it is still not enough. A gap in a fast one does not count, and neither does the wait after a jump. Where there is no lower one, it is opened again as it is, in case the player hangs. While video still comes in, but less than it needs, that takes twice as long, because it would throw away what has come.
- "Quality" is kept apart for at home, away, and on mobile data. On each of them it can be the best there is, as fast as the connection allows, or up to a number (PHN-5). Where it follows the connection it changes before the picture stops, and nobody is told. The rules above are for all others, and for what no lower quality can help.
- A player that never comes back from a seek is opened again at the place that was asked for last, or, where the picture can only start every few seconds, at the start before it: after 10 seconds, or after 30 in a video that the server converts, because the server may have to start anew at that place. What the last player takes to close does not count. When it hangs there again, the client goes one step further: an original file is repackaged by the server, which leaves its picture as it is, or converts one that it cannot copy, such as MPEG-2.
- A file without an index of its pictures (transport streams, MPEG and FLV) is repackaged by the server from the start when it goes on somewhere in the middle, and when someone jumps within the first 10 seconds. An FLV file is with the first jump whenever that comes, because players read those from the beginning up to there. The client says nothing about it, because nothing went wrong. It does so only where the server leaves the picture as it is and this person may have videos repackaged and converted, and never to a file that someone chose to see as it is. Where the server's version does not come, does not begin or stands still on a line that is good enough, the file itself plays after all, and has 30 seconds to find its way. When that fails as well, the server converts it.
- Some players do not find their way in some files. A jump in an original file goes to a repackaged one instead when the player refuses it, when it takes more than 5 seconds in a file without an index that the server may help with, or more than 10 when someone chose the original, or when it is more than 15 seconds from where it should be, twice in a row. The same goes for a picture that stands still after a jump, unless the line is what is too slow: then something came in, but less than the video needs. The client says that it is another stream once the server has handed it out. When the server is at another of its addresses by then, the file is not to blame. It is opened there as it would be from any other place.
- A player that goes back to the start by itself, as some do when the network was gone for a moment, is opened again at the last good place. The server never hears of the start, because that would wipe out where someone was.
- When the server or the network goes away, a video or a song says so and waits. As soon as the server answers again it goes on by itself from the same place, in the quality it had before. When someone pressed pause meanwhile, it stays paused. Trying again by hand plays. After ten minutes it waits for a key press instead, because nobody expects a picture or a sound any more.

**Check:** play a large film and slow the connection down to a tenth of what it needs. Do the same with eight tenths: after two short stops, the third one lowers the quality. On a fast line, take the connection away for eight seconds three times: the quality stays. In a film with ten seconds between the places where its picture can start, go back on a line that is just fast enough. Do the same with nine tenths and an account for which the server converts nothing: the picture stops now and then, and from the second time on it comes back without the film being opened again. Seek ten times in a row. On a slow line, press back while a seek hangs, and once more while the video is opened again: it goes to where the last press led. Press pause straight after a seek and see that the picture stands still. In a film that the server repackages after a jump, jump again and see that it stays at that place with the full picture. In a recording in MPEG-2, hold the connection up for 10 seconds during a jump, and see that the original file plays on. On a line that is just fast enough, go on in the middle of a recording in a transport stream, and jump in an FLV file: the picture is there within a few seconds, and the playback information says that the server repackages it. Take the network away for a minute during a film, and during a song, and touch nothing.

### PLY-8: what this device can play

- The client asks the device itself which video, sizes, frame rates, sound and HDR it plays. There is no list per model. Where a device does not answer, the client goes by what every device of its kind plays, and asks the server for the rest.
- That can change while the client runs, when a receiver is switched on or a window moves to another screen. The next video goes by what is true then, and the one that plays is left alone.
- Sound that a receiver decodes is known apart from sound the device decodes, with the channels each of them takes.
- What is known to be true of all devices of a platform, and cannot be asked for, stands in one place in that platform's code, with the reason.
- A video in HDR plays untouched where the screen shows it as HDR, and is converted to ordinary colours where not: by the player where that looks right, which spares the server, and otherwise by the server. The playback information says when the player did. Dolby Vision plays as HDR10 or HLG where the file has one of them inside. Dolby Vision without either is converted.
- A device may say it plays a video and then show its HDR in pale colours. Where the device can say what it is showing, the client checks once a second of video was seen, and once more after another second, because a screen can take a moment to change. Then it has the video converted from the same place. After two such titles it no longer tries that kind of file, until the software of the device or the app changes.
- A server that cannot convert such a video, or not fast enough, is not asked again for it: pale colours are better than a picture that stands still.
- A video that stands on its side, as those made with a phone may, plays as it is where the device takes the size that way round too. Without a word about it, one of 1080 by 1920 is too high for a decoder that goes up to 1920 by 1080.
- Only what does not fit is converted: the sound alone, or the packaging alone, where that is enough.
- Files of older kinds play as they are too where the device decodes them: DVD copies, Windows Media, Flash and DivX. What the device is known to refuse goes to the server at once, instead of failing first.
- Sound with more than two channels is converted to Dolby Digital where the device plays that, because soundbars and receivers often get only stereo from AAC. Music and stereo become AAC. Whoever chose a kind of sound in the settings gets that.
- The largest picture and the number of audio channels in the settings hold for what the server converts anyway. Each has a switch, off at first, that makes them hold for files this device would play by itself. The picture fits onto a screen of that size, and one that stands on its side onto a screen on its side: with 720p, a film in 4K comes with 1280 points across, and what a phone filmed upright with 720.
- The audio track someone picks is the one they hear, also in a file with tracks that the device cannot play.
- A video that plays badly without an error, such as without sound or in wrong colours, or that does not play at all, can be played another way: "How it is played" under "More", and a button where a failure is explained, offer the original file, repackaged by the server, or converted. That goes for this video only. The original file is then played even when the device should not know it. When a video does not play in the chosen way, or the connection is too slow for the original file, it goes on as always. A channel can only be converted, and nobody sees what they may not do.
- A file the player itself refused, and that then played for 20 seconds with help from the server, begins that way the next time. A bad connection, or a player that does not answer, is never remembered like that. It is forgotten when the software of the device or the app changes, and when someone chooses the original file and that plays after all.
- Settings shows what the device said, or that it was not asked. The playback information shows what the video is and what is on the screen. Kinds of HDR have the names that people know from their TV, such as "Dolby Vision (HDR10)" for a file that has both. On a computer and on Android TV it also says how many pictures came too late. On Android TV it names the decoder too, and how many pictures the screen shows a second.

**Check:** open "What this TV can play" and compare it with the maker's specifications. Play one video each of HDR10, HDR10+, HLG and Dolby Vision 5, 7 and 8, in HEVC and AV1, and HDR10 in VP9, and compare "On screen" with the file. Play a film with DTS or TrueHD and see that only the sound is converted. In a film with TrueHD, Dolby and a commentary, pick each of them and listen. Set the audio channels to stereo, and see that a film with Dolby 5.1 still plays as the original file, and no longer after switching it on for all sound. Set the largest picture to 720p, have a film in 4K and an upright video converted, and read their sizes in the playback information. During a film, have it repackaged, converted, and played as the original file again, and see each time that it goes on from the same place and that the playback information says so. Play a file that the device refuses twice, 20 seconds each, and see that it starts without the detour the second time.

### PLY-9: not blinding anyone in HDR

- While the screen shows HDR, everything the client draws is darker: subtitles, controls, menus and messages. White there would be as bright as the brightest light in the film.
- What counts is what the screen shows, not what the file is. A film the server converts to ordinary colours keeps ordinary white.
- The colours get darker, not see-through. Letters that overlap, as in Arabic, would show through each other.
- How bright is one choice, beside the look of the subtitles. It starts at 60 % and only shows on devices with HDR. A computer never does this (DSK-9).

**Check:** in a dark room, play a film in HDR10 with white subtitles, and open the menu. Compare with an ordinary film. Change the brightness while the film plays.

### PLY-10: the shape of the picture

- The picture has the shape it was made for. The pixels of DVDs, of channels in standard definition and of some in HD are not square: 720 × 576 can mean 16:9 as well as 4:3.
- Players and files count pixels. Where the server names another shape, and the two differ by more than 5 %, the server is right. Below that it is only rounding.
- A stream the server has converted may have square pixels already, or not. Comparing with the size that the player reports gets both right.
- This holds for files, channels and running recordings, in each of the picture sizes, and for the frame that is left free for the picture.

**Check:** play a DVD in 16:9 and one in 4:3, a channel in standard definition, and a broadcast with 1440 × 1080 pixels. A circle has to be round in each, also at a lower quality. A film in 2.40:1 has bars above and below, and no thin line at its edges.

### PLY-11: what is this about, and who is that

- "About this title" in the menu of a video opens beside it, with the description and everyone who is in it: pictures, names and roles, guest stars of an episode included. The video goes on.
- A long description scrolls first. After it, each press goes to the next person.
- Selecting someone opens their page. The video waits meanwhile, and goes on when they come back. In a group it does not wait.
- Nothing opens by itself, also not after a long pause.

**Check:** open it in an episode with guest stars and a long description. Read to the end, select someone, and go back. Do the same while the video is paused, and see that it stays paused.

### PLY-12: sleep timer

- "More" over a video and in the screen for music can stop what plays after 30, 60 or 90 minutes, or at the end of this episode, film or song. It says when that will be.
- In the last minute it asks, with "10 more minutes" under the remote. Putting the question away changes nothing about the end. Whoever listens to music on another page is only told.
- Stopping by itself is the same as pressing stop: the place is kept, and a channel gives its tuner back.
- The time runs on when someone starts something else, and a pause does not stop it. "At the end of this episode" ends with the episode: the next one is not announced, but whoever chooses it by hand still gets it, and then it stops after that one. Trailers and the parts of one film count as one.
- When the TV was off as the time came, or nothing played, it is forgotten. What someone starts then is not stopped.

**Check:** set 30 minutes during an episode, wait for the question, take ten more minutes, and let it run out. Resume the episode at the same place. Choose the end of the episode and watch it through. Do both with music, and with a channel.

### PLY-13: styled subtitles

- Subtitles in ASS and SSA, as anime has them, look as their makers meant them: their fonts, colours, edges and glows, signs in their place in the picture, also at an angle and from top to bottom, shapes, movement, fading, and songs that change colour as they are sung. The client draws them itself, so that the video need not be converted and HDR stays. libass, which most other players use, is the measure: where the two differ, this client is wrong.
- One choice stands with the look of subtitles, in the settings and during a video: "As the file has them", which it starts with, or "In my own look". It belongs to the person and works at once. Size, colour, background, edge and height, and how large everything is (ENV-6), are for the second one. The timing and the brightness in HDR are for both.
- The fonts come from the video or from the file itself, and are found by the names within them, not by the names of their files. Those that the lines ask for are fetched first and no others are kept, 32 MB at most for a video. Where a client cannot give fonts back while it runs, it takes 96 MB at most of all videos together, each font once. Those that come after that are left out until the app is started again, and the log says which. Subtitles wait up to 8 seconds for them, the video never does. A font that cannot be read is passed over, and letters that no font has come in the typeface of everything else (ENV-7), bold and leaning where the file wants them so.
- Colours are those that other players show. Files made for older video, or that do not say what they are made for, have theirs fitted to a video in HD, so that what covers a wall in the picture has the colour of the wall.
- The canvas of the file lies exactly over the video, also when that is zoomed or has black bars. When controls, a menu or the edge of a zoomed video are in the way, lines without a place of their own move, and get smaller where there is no room. Signs stay. What runs out of the video is meant to.
- A second language is plain text, at the top, as the bottom belongs to the file.
- The video never waits for subtitles. Lines that stand still, or only move or fade, are drawn once. When too much has to be drawn at once for the device, glows go first, then shadows and the edges of shapes, then shapes. Words stay, and so does what has been drawn already.
- What the client does not know in a file it leaves out, and never shows it as text. A damaged file costs what is damaged. When the file cannot be had at all, its words are shown as plain text, without a notice.
- On Android and on a computer they come out of the film at first (PLY-5), in their whole look. Once the server has all of them those take their place, and nobody sees the change. When it has none, or too many, those out of the film stay.
- A file of more than 24 MB is not read, because a TV has no room for it beside the video. The words alone, as the server hands them out, take about as much. So the client says that the subtitles could not be loaded, and offers to have the server draw them in (PLY-5). Servers send such a file and the fonts whole, whatever part is asked for, so the client looks at the size before it fetches them.

**Check:** play an episode of an anime with signs and a song, and compare it with VLC or mpv on a computer, at the same moments: dialogue, a sign that moves with the picture, and the song. Open the controls and a menu, zoom in, and jump back and forth. Change to "In my own look" and back while it plays. Show a second language. Shift the timing. Do it with a film in HDR as well: the TV keeps showing HDR, and the server does not convert. Take subtitles that lie beside the video, and an old file in SSA. Stay on a busy scene: the video does not stutter.

### PLY-14: when the device takes the sound away

- Where other apps play as well, a call, another app or pulling out the headphones pauses the video or the music at once. The screen, the server and the remotes on phones say so, and nothing is opened again because it stands still.
- When the device gives the sound back, as Android does after a call, it goes on by itself from the same place. When the device says nothing of the kind, as after the headphones were pulled out or another app has taken over for good, it waits for someone.
- Whoever presses Pause meanwhile is not overruled when the sound comes back. Whoever presses Play asks the device for the sound again, and when that is refused it stays paused.
- What was opened again or chosen meanwhile does not go on by itself because a call ends.
- A call often hides the app as well, which gives the player back to the device where nothing plays out of sight. Music then goes on when someone comes back within ten minutes (MUS-1), or once the call is over if that is later. A video waits for someone. After the headphones were pulled out or another app took over for good, music waits as well.
- A theme song is over then and does not come back.

**Check:** on a phone or an Android TV, play a film and a song, and for each take a call and end it, start music in another app, and pull out the headphones. Do the first again and press Pause during the call, and once more and press Play. Each time look at the dashboard of the server: it says paused while it is. Wait a minute before going on: the video is not opened again. With music, open the screen of the call so that it hides the app, and come back after the call, and once more during it. Pull out the headphones, leave the app for a minute and come back: it stays silent.

### PLY-15: see why a video stops

- Once somebody has turned the playback information on, it is there in every video and channel that they play on this device, also after a restart, until they turn it off in the same menu. Back leaves the video and does not turn it off. Other people on the device do not get it.
- The playback information of every video shows how much is coming in and how much is in the buffer: films and episodes, as the original file or converted, recordings and channels. Each is a number with one decimal and a graph of the last minute, new once a second.
- The buffer is the video that has reached the device and was not shown yet. It shrinks when the way from the server to the device is too slow for the video, and is empty when the picture stops. As long as it is full, no more comes in than the video needs, however fast the connection is.
- "Coming in" is an average, because pieces come one at a time with nothing in between. It goes from the moment a piece began to come to the moment another did, at least 12 seconds apart, so that it stays the same whatever the length of the pieces. A piece begins after a second in which less than a quarter of the usual came. When the next one is later than any of those before, the average goes on to now, and falls to nothing when nothing comes. A jump, another channel or a player that was opened again starts it afresh, without a leap.
- What is unknown for a while is a gap in the graph, and better than a wrong number. Where the client has to work out the buffer, there are more of those: on a line that is about as fast as the video needs, and with a server that converts about as fast as the video is watched. What a device never says, and nobody can work out, is left out.
- A server says how far it is with a film only while it converts it. Once it is through, it falls silent. The buffer stays known then, and the information says that 100 % is converted.
- Whoever opens the information after a film stopped sees the minute before, with what led to it. So the client notes once a second what has come in and where the picture is, from the start of every film on. That takes no request and no time worth mentioning.
- Everything else waits until someone looks: the list of the pieces of a converted film, how far the server is with it, and all about channels and running recordings. Of those, the time in which the information was closed is a gap, and "Coming in" starts afresh after it.

**Check:** turn the information on in a film, leave it with Back, close the app, and play a channel: it is there. Switch to someone else: it is not. Turn it off, and it stays off. Open the information on a large film: the buffer stays about the same, and "Coming in" is about the bitrate of the file. Slow the connection down to half of that: the buffer shrinks by about half a second each second, and the picture stops when nothing is left. Put it right, and see the buffer grow again. Jump, and see a gap instead of a leap. Do the same with a film that the server converts. Go on until the server has all of a short one ready, long before its end: "Converted" says 100 %, and the graph of the buffer goes on. Take the connection away with the information closed, open it once the picture stands still, and see the buffer shrink to nothing in the graph.

### PLY-16: a quality of one's own

- Beside the list of qualities somebody can put one together: a codec, the most lines and a bitrate. Each can be left to the server. The codecs have their names, and only those are offered that this device plays in what a server sends: H.264, HEVC and AV1. Whoever never opens this sees nothing new, and their servers are asked the same as before, to the letter.
- **Custom…** stands at the end of the list of qualities in the player, and of those in the settings: at home, away from home and on mobile data. In the player it is there for every video that the server may convert, also for one so small that the list has nothing less. While it counts, the list and the menu say what it is, such as "Custom: AV1 · 1080p · 4 Mbps". Music has none of it.
- Its page has three rows. Left and right go through what there is on a remote and a keyboard, and arrows do that for a finger and a mouse. OK, or a press beside the arrows, shows all codecs or resolutions with what each means. The bitrate goes from 0.3 to 120 Mbps, in steps that are smaller where there is little, and faster while the key is held. It can also be typed, with the digits of a remote or a keyboard, or on the screen. Beside it stands how much that is in an hour.
- One button takes it. Back leaves everything as it was. Whoever put one together before finds it there again, with the highlight on the button, so it takes one press.
- Before anything begins, the app says what this server makes of this very title: the codec, the size, and about how large it is. That comes from the server, and it starts nothing there. Where that is not what was chosen, a sentence says why: the server's owner has switched the codec off, so few bits are too little for so many lines, the file has no more than this, the server converts nothing for this person, or this device does not play it. A codec that is switched off stays in the list with that reason, and somebody who runs the server is told where the switch is. The app changes nothing there. When the server does not answer within a few seconds, or does not say what it makes, the page says so, and the choice can be used all the same. It follows each change after a short moment. In the settings no title is meant, so there it says what holds for all, and which codecs are switched off.
- It holds where it was chosen, as every other quality does: at home, away, or on mobile data. The app remembers what each person last put together on this device, also after they went back to another quality.
- The server makes a new picture for it, unless the file already has all of it: then it comes as it is. The sound is only converted where that is needed.
- A codec that the server's owner has switched off is not used. The server takes the next one it may. It always hears the wish together with the others, because it would make one that is named alone although that is switched off.
- The size is the one of a screen: with 720p, a film comes with 1280 points across, and an upright video with 720. The settings under "Converting" are for everything else.
- It does not follow the connection. When the line is too slow, the bitrate goes down as in PLY-7, and the codec stays.
- When the server cannot convert as fast as the video plays, it goes on with what the server makes by itself, in the same size and with the same bitrate, and the app says that the codec was the reason. That is so whatever codec the settings under "Converting" have. It begins that way with the next video that is as much work, and says so again, until somebody chooses that codec once more or the app is started anew. With H.264, which it makes by itself anyway, the bitrate goes down instead. A slow line is never taken for a slow server. Whoever opens the page again reads that the codec was too slow, and that choosing it tries it once more.
- The playback information says that the quality is a custom one and which, and beside it what really comes, as the server tells it: codec, size and bitrate. When the codec was too slow, that stands there as the reason. For a smaller copy on this device it says how that was chosen and what it is.
- When nothing comes of it at all, the video plays as it would without, and says so.
- A channel can come in H.264 or HEVC. There is no AV1 in what servers send of channels, so with AV1 chosen the server makes what it always does.
- A Chromecast has formats of its own. It gets the bitrate, and neither codec nor size. The same goes for another device that somebody controls from here.
- A title that is on this device plays from here, and the list begins with that and what it is, such as "On this phone" with "AV1 · 1080p · 3.8 Mbps". Somebody can have it from the server for this time, in any quality: the next one plays from here again, and so does the same one later. Another version of it, which is not here, comes from the server as it was put together. Its list begins with the one that is here as well, and whoever takes that goes on in it from the same place. What is here is only offered while it has the sound that is on and the subtitles can be shown without the server.

**Check:** choose HEVC, 720p and 3 Mbit/s in a film in 4K, and read codec and size in the playback information. See that the app said the same before. Do it with AV1 on a server that has it switched off, with 1080p and 1 Mbit/s, and with a file that is H.264 in 1080p already and exactly that chosen. Go to another person and back: what was put together is still there. Slow the line down to 1 Mbit/s: it is still HEVC. Give the server two threads only and choose AV1: after a short while it plays in H.264, and the app says why. Do that once more with HEVC under "Converting". Take a film along in its 1080p version, choose 720p, and play its 4K version: it comes in 720p. Put it together on a channel, on a phone at home and then on mobile data. Do it with a remote, a mouse, a keyboard and a finger, also in large texts and on a phone that lies on its side: nothing is out of reach. Type 4.5 as a bitrate, and then 500. Change something and go back: nothing has changed. Read the page in the settings with a codec switched off. Play a title that is here, go over to the server and back, and do it without the server. Play a version of it that is not here, and go over to the one that is: it goes on from the same place, from the device. Put a quality together for a video of 400 kbit/s.

## Music

### MUS-1: music goes on while someone does something else

- Leaving the screen of what is playing leaves the music on. A small sign of it stays on every other screen, except over a video, a photo or a book, and can be reached with the arrow keys. On a page that scrolls under it, it goes with the top of the page and comes back with it. For a finger, and where a page is narrow, a strip at the lower edge takes its place (PHN-7).
- The keys for play, pause, stop, next and previous work on every screen while music plays, also in photos and books, where they otherwise turn pages and run the slideshow. On a list they start what is highlighted only while nothing plays. The keys for forward and rewind go as far as PLY-1 says.
- Starting a video ends the music. Opening a page with a theme song does not.
- A song that cannot be played is passed over. After several in a row the music stops and says why, on whatever screen someone is, and the sign shows it. While the server is only out of reach, it waits.
- An audiobook plays on the same screen, from where it was left, without what only makes sense for songs: lyrics, shuffling, repeating and instant mixes. How far someone got shows in the lists as soon as it stops.
- When a TV hides the app, the music pauses. It goes on by itself when the app is back within ten minutes, and stays silent after that. Where PPL-1 asks who is there first, it does not go on. On phones, tablets and computers it plays on out of sight (PHN-30, IOS-9).

**Check:** start an album, go back twice and move through a library with the sign on screen. Press pause and next there, and once more on a photo and in a book. Reach the sign with the arrow keys and open it. Start a film. Play an audiobook that was begun, and stop it. Hide the app for a minute, and for a quarter of an hour.

### MUS-2: what a selected song does

- In an album, a playlist or a list, it plays from that song, and the rest follows in the order on screen. In a list of thousands the music starts at once and the rest is added while it plays.
- A song on its own, such as one in a row on the home screen, is where an instant mix starts.
- Shuffling can be turned off again while the music plays, and the songs go back to their order.
- The queue can be changed while it plays: move, take out, play next, clear, save as a playlist. The song that plays is not interrupted.

**Check:** select the third song of an album, shuffle, and turn shuffling off. In a library of 20,000 songs hold the down key, then select a song.

### MUS-3: lyrics

- With times, the line being sung stays at the same height and the words move. Where each word has its own time, the words light up one by one.
- Moving through them stops the following, and selecting a line goes to it in the song. Eight seconds after the last key press they follow the song again. The wheel does the same: one can read ahead with it, and click a line.
- Without times they stay still and are read with the arrow keys. Words that fit on the screen do not take the remote.
- Whether they are shown is remembered for the person.

**Check:** a song with times per line, one with times per word, one with 40 lines without times, one with three, and one without any. Let one run into the next while the remote is in the lyrics.

### MUS-4: every song equally loud

- Follows the gain the server knows. Song by song uses that of the song, album by album that of its album, so that quiet songs stay quiet there. Without one, the other counts. Without either, the song plays as it is.
- Never makes anything louder than the volume of the device allows, only quieter.

**Check:** play a loud and a quiet song with it off, song by song and album by album. Change it while a song plays.

### MUS-5: nothing burns in

- Five minutes after the last key press, however many songs have come and gone meanwhile, what is playing becomes small, on black, and moves every half minute. The line being sung stays with it. Any key brings the screen back and does nothing else. On a computer only in full screen (DSK-9).

**Check:** leave the screen of what is playing alone for ten minutes, with a song that has lyrics. Do the same with an album of short songs, also on the home page where ATV-4 asks for it.

## In the car

How to try this, with a car or without one, is in [car.md](car.md).

### CAR-1: what is there to choose

- Four places: Home, Music, Books, and Films & TV (CAR-5). Below each there are at most three levels, and no list has more than 200 entries, because cars cut longer ones off without a word. No car has room for a fifth place, so the playlists stand first in Music.
- Home plays with one touch, whatever is chosen: everything mixed, the favourites mixed, or a mix that starts from the song heard last, then what was on last at its place, the books someone has begun, and the albums and playlists heard last. It is there at once, from what the device remembers, and corrected when the server has answered.
- What has an order plays when it is chosen: an album, a playlist, a book. What is a heap opens, with Shuffle on top: an artist, a genre, the favourites. A song from a playlist takes the list along, and of a playlist with videos in it their sound plays. A playlist opens with Shuffle and In order above its songs, and an artist or a genre with its albums, the newest first.
- A list of up to 200 names is one list. A longer one is cut by letter, and a letter with more than 200 names once more, such as "Sa – Sh". Below a letter an artist or a genre plays at once, because another level would be one too many. The favourites are cut by letter from 50 of a kind on.
- A queue has room for 300 titles. Of a longer playlist the first ones play, of a book in more files those around the place someone is at, and Shuffle picks from all of it.
- Playlists begin with those used last on this device, because the server does not know which those were. Books begin with those someone has begun, and say how far they are. A book has Go on and From the start above its chapters or files.
- Whoever has written audiobooks only is not among the artists.
- An entry that a car has kept still works after the app or the device was started again. A book that is on this device goes on without the server.
- There is never an empty list. One sentence says that nobody is signed in, that the server cannot be reached, or that nothing is there. An answer that takes longer than eight seconds counts as a server that cannot be reached.

**Check:** with a library of thousands of albums, artists and songs, walk through every place to its end, choose something on every level and read the names while the car stands. Do it with a small library, with one without books or playlists, and with an artist who only sings along on the albums of others. End the app, start it again and choose something from a list that is still on the screen. Hear half of a book in several files on another device and choose it at Home. Switch the server off: Home still shows what was heard last, and every other place says why it is empty.

### CAR-2: asking for something

- Someone says the name of a song, an album, an artist, a playlist, a book, a film, a series or a channel, in this order where a name is that of several. What is called exactly that comes before what only begins with it, and that before what has it somewhere. Of several songs with the same name, the favourite plays, or else the one heard most.
- "Home by Someone" finds the song or album of that artist. "Stand by Me" is a name all the same.
- Accents, capitals, signs and a "the" in front make no difference. "Simon and Garfunkel" finds "Simon & Garfunkel", and "dont stop" finds "Don't Stop".
- A song goes on with others like it, an artist plays mixed, an album and a playlist in their order, and a book or a film where it was left. A series goes on with the episode that is next.
- "Play jazz" plays a genre mixed when the device understood it as one, and only where a genre is called exactly that.
- When nothing goes by that name, it says so. It never plays something else instead.
- The list of channels is only waited for where nothing else is called what was said, and then for a few seconds at most. Without it everything else is still found.
- "Play" and nothing more goes on with what was on last, at its place. Where this device knows of nothing, it is the album, playlist or book heard last on any device, and else the whole library mixed.

**Check:** ask for each of the eight kinds, for a song by its artist, for a name with an accent without saying it, and for a name that is both a song and an album. Ask for something that is not there. Pause a song in the middle, end the app and say "play".

### CAR-3: the car, with Android Auto

- The four places stand at the top with a sign each. Albums, playlists, artists and books are shown by their pictures, songs and letters as lines. Headings part what belongs together, and a book shows how far someone is in it.
- What plays has its picture, its line, pause, the songs before and after, the heart, Shuffle and Repeat. The queue can be opened, and a touch on one of its songs plays that. An audiobook has 30 seconds back and on and its speed instead (PHN-30).
- Nothing has to be opened on the phone first, and it can stay locked. A list is there within a second and music within two, also when the app was not running. While one waits, what was chosen has its name and picture in the car, unless Android has ended the app since the list was shown.
- It never begins by itself. A car that is plugged in shows what was heard last, and it goes on with one touch.
- The car has the music of whoever used the app on the phone last, also where the phone would ask for a PIN: nobody can enter one while they drive. Nothing there says who that is or that there are others. For somebody with a PIN who was never let in on this phone (PHN-4) the car says the same as when nobody is signed in, until they have entered it. Once somebody else is chosen on the phone, every list in the car is theirs.
- Pictures come from the phone. The car never learns the address of the server. Lists and pictures go only to Android Auto and to what Android trusts, and every other app is turned away (PHN-30).
- What Bluetooth alone can do is what headphones can: the title, pause, and the songs before and after. It gets no lists, because it would ask for them each time that the phone is switched on.

**Check:** restart the phone, leave it locked and plug it into the car. Choose an album, an artist, a letter and a song of a playlist, and see how long each takes. Open the queue and take its tenth song. Press the heart, Shuffle and Repeat, and see them in the app. Look for something by its name, where the car offers that. Play a book, go back and on in it, change its speed, and look at how far it is in the list afterwards. Choose another person on the phone while the car shows Home. Unplug it, plug it in again: it is silent until somebody presses play. Look at all of it by day and by night.

### CAR-4: when something is missing

- When nobody is signed in, the car says so over its whole screen, and that one has to park and sign in on the phone. The lists are there as soon as somebody has.
- When the server cannot be reached, or a place is empty, the list has that sentence as its only line. A touch on it tries again.
- When something that was chosen or said cannot be played, the car shows the sentence for a moment. What was on before plays on, and its line stays where it is.
- When Android has ended the app meanwhile, the next touch begins it again, and the lists that the car still shows work.
- No sentence asks anybody to do something on the phone while they drive.

**Check:** sign out on the phone while the car shows a list, touch something, and sign in again. Switch the server off, open Playlists, switch it on and touch the sentence. Ask for something that is not there while a song plays. `adb shell am kill org.everyfin` while nothing plays, and choose an album in the car.

### CAR-5: films, series and channels, to listen to

- All that has a picture can be listened to in the car: films, series, music videos and other videos, channels and recordings, also one that is still being made. Never does any of it show a picture, or begin to when the car is parked.
- Films & TV begins with what someone has begun, then the next episodes, then the favourite channels, each under its heading. Below stand Films, Series, Videos, Channels and Recordings, and only those that hold something for this person.
- A film, a channel or a recording plays when it is chosen. A series opens, with Go on above its episodes, which stand by season with the specials last. A channel says what is on right now.
- Everything goes on where it was left on any device, a film as well as an episode. The server hears where someone is and what they have finished, so it goes on from there at home.
- What someone finished elsewhere in the meantime is over. Go on takes what comes next, past everything they saw since, and begins anew where nothing comes next. A film in several files goes on in the file that was on.
- An episode is followed by the next one, unless this person has switched that off (Settings, Playback). There is no question and nothing to skip, and no trailer comes first.
- What plays says the name and the series with the number of the episode, on the car, the lock screen and in the app. There it looks like music, and has the buttons for back and on by some seconds, as far as this person has set them.
- What was begun for its sound stays that. When somebody opens such a title in the app, it has the button "Watch": the picture comes at the place the sound has, and what follows has one too.
- Only sound comes over the line: at most about 90 MB an hour, however large the film is. The server makes it on the way, as a radio station does. Where it cannot leave the picture out, which are channels, running recordings and another language than the usual one, it sends one the size of a stamp, and the phone does not even decode it. A server that may not convert for this person sends the file as it is.

**Check:** begin a film at home and stop in the middle, choose it in the car, listen for five minutes and go on with it at home. Let an episode end in the car. Jump back and on, and look at the data that the phone has used after an hour. Choose a favourite channel, a recording that is still running, and a film of which you usually hear another language. Search for a series by its name. Leave an episode in the middle in the car, watch it and the next one to the end at home, and press play in the car. Go through a tunnel with a film: it goes on where it was, and nothing from before is heard.

### CAR-6: the app on the screen of a car

- In a car with Android built in, the app itself is on the car's screen while that is parked, with all its pages and with films in their picture. It looks like on a tablet, and has no small window, no button to turn the screen, and nothing that opens another app, such as a trailer that only YouTube has.
- Once the car leaves park, the picture is gone, within half a second. The sound goes on where it is and does not begin anew. The car shows the name, pause, and the buttons for back and on by some seconds. Everything that follows is only listened to as well.
- Never is there a moving picture while the car drives, whatever a car allows. The car itself says when it is parked. As long as it does not, or never does, there is sound and no picture.
- Where a car leaves the app uncovered while it drives, there is only the sentence that it is back once the car is parked. No touch does anything then, and the buttons on the wheel still do.
- Parked again, the picture is back at the place that the sound has by then, as soon as somebody sees the app. Some cars want a tap on "Exit Drive View" first.
- A film that was paused stays paused, also when it is parked again, until somebody presses play. Then it is heard while the car drives, and seen while it is parked. The same goes for one that somebody had left before the car drove off.
- When a film is over while the car drives, the next episode follows as sound, and has its picture once the car is parked. Where nothing follows, the app is as it was before the film.
- After ten seconds of driving only the sound comes over the line, as in CAR-5, and the player decodes no picture from the start. The change may be heard as a short break. A channel and a recording that is still being made stay as they are, because they would have to begin anew.
- What was begun in the car's own lists stays sound when the car is parked, until somebody presses "Watch" in the app (CAR-5).
- With Android Auto, where a phone does the work, there are only lists and sound, unless somebody has installed the file of CAR-7.

**Check:** begin a film while the car is parked, drive off, listen for a minute and park. Drive off while a film still loads, right after a jump, while it is paused, with a channel, and with a recording that is still running. Leave the film for the car's map, drive off, press play on the wheel, park and open the app. Drive off a minute before the end of an episode. Drive off on the home page after a film was on. Without a car: [car.md](car.md).

### CAR-7: the app on the screen of a car, from a phone

- Android Auto can have the app with all its pages on the car's screen while that is parked, films in their picture included. Google does not support that for films, so it needs a file of its own that people make and install by hand ([car.md](car.md)). What everybody gets, and what a shop would get, is not offered there. Phones with Android 15 or newer.
- There is one app and not two: it goes over to the car as it is, with its page, the film, its place and the queue, and the phone shows its home screen. Opened on the phone it comes back the same way.
- When the car is gone, because somebody pulls the cable or the connection ends, a film is paused, and the phone has it at its place. That is so as well where Android puts the app in front on the phone by itself. Music is not paused by that.
- When Android Auto only takes its screen away and the car is still there, the sound goes on. An app that lands on the phone by that has no picture either until somebody asks for it with "Watch".
- Its pages take the room that they get, low, wide or upright, and all of it works with a finger. There is no small window, no button to turn the screen, and nothing that opens another app, such as a trailer that only YouTube has. The file does not look for new versions, because those would take the screen of the car away again.
- Never is there a moving picture while the car drives. Two things have to be so for one, and neither knows of the other: Android Auto shows the app and nothing in front of it, and the phone has lain still for eight seconds. When one of them is not so, or nobody can tell, there is only the sound, which goes on where it is. The pages themselves only Android Auto keeps from whoever drives, because the phone cannot tell a car from a hand.
- The app needs no permission for that, and asks for none. Whoever holds the phone in their hand gets no picture either, and the page of what plays says so.
- The picture comes by itself only where the phone lies still from the moment that the app is on the car's screen. Once the phone has moved, or the car has shown something else meanwhile, there is the sound until somebody asks for the picture with "Watch", because a car that waits at a light is as still as a parked one. One touch is enough until the phone moves again.
- That goes for whatever plays there and whoever began it: the next episode, a title that a group goes on to, a video in a slideshow, a theme video behind a page.
- While the car shows something else, whatever that is, the sound goes on, as in CAR-6. Music, and what was begun in the car's own lists, is as it is in CAR-3 and CAR-5.
- On any other screen, such as a monitor, nothing of this happens, unless Android Auto says later that there is a car. On a phone without a car nothing is asked and nothing listens.

**Check:** begin a film on the phone, plug it into a parked car and open the app on its screen: the sound goes on, the picture follows, and the phone shows its home screen. Take the phone into your hand: the picture is gone and a sentence says why. Put it down, and touch "Watch" when it is offered. Open the car's map, come back, and touch "Watch" again. Pull the cable while the phone is awake and unlocked: the film is paused. Open the app on the phone. Then with a passenger who watches the screen: put the car in gear, drive off, wait at a light, open the car's map, drive on, come back to the app at the next light, and park again. At no moment of that is there a picture that moves, and the sound does not stop. Without a car: [car.md](car.md).

## Without the server

### OFF-1: what can be taken along

- Films, episodes and other videos, songs, books and audiobooks, and as a whole a season, an album or a playlist. Or always the next three episodes of a series, which move on with what is watched on any device.
- Only what the server lets this person download. Without that right nothing is offered.
- It is the file as it is on the server whenever this device plays that by itself, with the sound that would play now, unless somebody wants it smaller (OFF-6). With several versions the first such one is taken, unless someone chooses another. A version that someone chose stays the one that comes, for as long as the server has it.
- When it plays none of them, as an iPhone does with most MKV films, the server makes a copy that it does play. That is one tap like any other download, and stands in the same list with the same signs. The picture stays as it is wherever the device can show it, sound is converted only where it cannot be played, and the picture only when nothing else is left. The size is said as "about". It has one sound: the one that would play now, unless someone chooses another, and only those are offered that the server may make. When it may not make the one that would play, nobody gets another without choosing it. With the server there, the other tracks of the file are still there to choose. What breaks off goes on where it was. Someone whom the server does not let convert is told so before anything is fetched, and of a season or an album those titles are left out, and it says how many.
- Its subtitles come along, its pictures, chapters, seek pictures and lyrics, and all that its page says, also about the season, series, album or artist it belongs to. Pictures of people do not.
- Videos come one after another and songs three at a time, in the order they were asked for. The server converts one thing at a time for a device, songs included. What broke off goes on from the same byte, also after the app was ended or the device was started again. It only begins again when the server has another file by now.
- Without a word it uses networks that cost nothing by the byte. The others have to be allowed, for everything in the settings or for each title or season by itself. What is under way stops when the device changes over to one.
- Whoever takes something again, such as a season with a new episode, keeps what is here, and only the rest comes. A title comes again when someone chooses another version, other sound or another quality, or when the server has another file by now. One title can be here with two sounds, and each plays without the server.
- 1 GB always stays free on the device. When there is no room it waits, and goes on once there is.
- When the server is away or the line breaks, it tries again after half a minute, then after twice as long each time, up to an hour, and at once when someone asks for it, when there is another network, or when the app sees that the server is back. When the server refuses or no longer has the file, it says so and stops trying. A file that is missing is asked for once more whenever the app comes into view, as long as the server lists the title.
- Two people on one device who want the same title share the file. Each sees only their own, and the file goes with the last of them. Whoever signs out takes theirs along. When the server ends a sign-in, everything stays until that person is back.
- One title can be taken away, a season, everything, or all that was watched. An episode that someone took away does not come back with the next three. Nothing is left behind that belongs to nobody.
- A title that is gone on the server stays here, with the place someone is at. One that this person may not see or download any more goes as soon as the server has said so, also when a whole library was taken from them.

**Check:** take a film along and pull the network out in the middle, then end the app in the middle, then restart the device: each time it goes on where it was, and the film plays to its end. Take a season, an album of several hundred songs, a playlist and a book. Fill the device up to 2 GB and take a long film. Take the same film as two people and remove it as one of them. Choose the next three episodes of a series, watch one here and one on a TV: two more come. Take the right to download away from someone in the dashboard and open the app as them. Do the same with the library a film is from. On an iPhone take an MKV film with HDR and DTS along, and a season of MKV episodes: each plays without the server in full length, with jumps, subtitles and the right sound, and HDR is still HDR. Do the same with a recording in TS, pull the network out in the middle, and look at its last minute. Take a film in its second language, put a subtitle file beside it on the server, and play it again: it is still in that language, and the menu says so.

### OFF-2: watched here, told later

- A title that is on this device plays from it, also when the server is there, with its subtitles, chapters and seek pictures. It starts without waiting for the server, and without the trailers that would come first when the server does not name them within a second. When the server has another file by now, the one that is here plays as it came, with its own tracks.
- Where someone stopped, what they have watched and what they marked as a favourite is written down here at once, and shown everywhere on this device. The server hears of it at once when it is there, and otherwise as soon as it is back, with the day and time it happened.
- When the same title was watched elsewhere meanwhile, the later one holds, in both directions. A clock of the device that is wrong changes nothing about that.
- A film or episode that was watched before and is only looked at stays watched.
- On a phone it is told without anybody opening the app, see OFF-4.
- None of it is lost when the app is ended, the device is started again or the title is taken away before the server is back.
- A server that says nothing for a second counts as away for what is here. Nobody has to choose between "online" and "offline".

**Check:** switch the network off, watch half of a film, a whole episode and mark a song. End the app, start it, and switch the network on: a TV goes on at the same place, and the dashboard has the right times. Switch it off again, watch a quarter of a film here, then half of it on a TV, and switch it on: both go on in the middle. Do it the other way round. Set the clock of the device back by a day and do it once more.

### OFF-3: On this phone

- "Download" is on the page and in the menu of everything that can be taken along, and for several titles that were chosen in a list. Where nothing is to be chosen, one tap is all, and a line says that it is on its way. Otherwise a sheet comes first, with the versions of a film and their size, the quality (OFF-6), the sound where there are several, whether it may only come over Wi-Fi, what the server makes of it, and how much is free. It also comes when something will be missing, when there is no room, and on mobile data.
- A series that is chosen among others means the next three episodes of it, and the sheet says so.
- **On this phone** (On this tablet) is behind the picture of whoever is watching. As soon as they have something here, it is also a line above the libraries and a place that the search can look in. It shows how much room is left and what these downloads take of it, what is on its way, films and series, and music and books, each with its size.
- What is on its way has a line that fills up, how much there is of it, and how long it still takes. When it waits, it says for what: Wi-Fi, a network, the server, its turn, room, or the card. Beside it is one button, to have it wait or go on, or to take away what will not come. Its menu lets it come over mobile data after all, or only over Wi-Fi again, for this one alone.
- An episode or a song that is here has a small sign in its list, which a screen reader says too. On the page of a title, a season, an album and a playlist, and in the menu, the button says whether it is on its way or here, and then takes it away again.
- "Remove what you've watched" has the size that it frees. It means films, episodes and other videos, never songs and books. By itself that only happens when somebody has switched it on, only for what was watched since it was taken along, and never while something plays. A film that somebody has seen before and watches again counts once they have come to its end again.
- Among the settings: mobile data, off until somebody wants it. That holds at once for everything on its way, and for what comes later, except where somebody chose otherwise for one alone. Also among them: where files go when there is a card, what was watched, and removing everything. Files that were on another place stay there and play from there. What is only half here goes on where it is while there is room, and otherwise where files go now, with what there is of it.
- When the card is taken out, the list stays, says that it waits for the card, and goes on once it is back. Nothing is fetched anew in the meantime, wherever new files go by then, and also after a restart. Whoever does not have that card any more removes the title and downloads it again.
- It goes on when the app is put away, swiped away or ended by the phone, and after the phone was started again. A line of the phone shows what comes and how far it is, or what it waits for, with "Pause". Pressing it opens On this phone. The phone is asked whether that line may be shown at the first download, and a no changes nothing else.
- What somebody with a PIN takes along nobody else gets to see: not on this page, not in the search, and that line has only their number in it.
- There is none of this on TVs and computers.

**Check:** on a phone, take a film with two versions, a season, an album and a playlist along. Swipe the app away and look at the line of the phone, press "Pause" there, and press the line. Go on, switch to plane mode in the middle and back, and start the phone again in the middle. Turn Wi-Fi off: everything waits, except what was allowed to come. Choose the card, take a season along, and take the card out in the middle. Fill the phone up. Do it as somebody with a PIN, and then look for a trace of it as somebody else. Hold a series and two films, and take them along together. Look at everything on a small phone, one on its side and a tablet, in large texts and with a screen reader.

### OFF-4: without the server

- Whoever has something here sees the first page of the app within a second, whether the server is there or not. Without the server that is On this phone: at once when there is no network, and a second later when the server says nothing. It is the same for whoever is chosen later.
- "No connection to …" stands at the top of the places, above what is still here. A press on it tries again. The other places say in a sentence that they need the server, instead of waiting for it. What somebody had open before stays.
- The search finds what is here, and says that it looks only there.
- Everything here plays as it always does: on the page of a title, in the queue, as a mix, from the lock screen and in the car, where On this phone comes first then. Its pages have their texts and pictures.
- The app sees by itself that the server is back, within five seconds, also when nobody presses anything, and everything is as before. A page that somebody is reading does not go away.
- A single list that fails or takes too long is no reason to do without the server. Only that one says so, as for somebody who has nothing here.
- When a film was watched meanwhile, or something marked, its page says "Your server hears of this once it can be reached". That goes once the server has it. **Nobody has to open the app for that:** the phone tells the server as soon as it has any network, also over mobile data, because it is so little. When the server does not answer then, it tries again after ten minutes, and then after ten minutes more each time, also after a restart of the phone. When everything is told, the app is ended again.
- Whoever has nothing here sees what they always saw.

**Check:** put the phone into plane mode and end the app. Open it: the first page is there within a second, and a film from it plays. Mark another as a favourite and go to its page. Swipe the app away and end plane mode, on mobile data and without the charger: within a few seconds the film is a favourite in a browser, with the app still closed. Do the same with the server switched off, start the phone again, and switch the server on after a quarter of an hour: it is told within half an hour more. With the app open, unplug the server and plug it in again without touching the phone. Start the car without the server and play an album from it.

### OFF-5: downloads while an iPhone or iPad sleeps

OFF-3 and OFF-4 hold here too, with what iOS makes different: it has no line for what comes and no card, and it decides by itself when the server hears what it has missed.

- What was taken along goes on coming while the app is out of sight, while the screen is off, and after iOS has ended the app to make room. Whoever opens the app again finds all of that here within a few seconds, a film of several gigabytes included. That is so on mobile data and without the server, too.
- The same holds out of sight as in sight: only networks that cost nothing by the byte unless someone allowed others, one video and three songs at a time, and 1 GB stays free. That goes for copies that the server makes, too.
- A server that is away for a while, such as while it starts anew, costs no more than that while. As soon as more of a film comes again, all that is left of it is ordered once more, so it goes on coming while the device sleeps.
- When the server is reached at another address by then, or the person has signed in anew, everything that has come still counts. At most the last 64 MB are loaded once more. The same goes for what someone has wait.
- Someone who closes the app by hand stops all of it, as iOS has it for every app. It goes on when they open it.
- A copy that the server makes (OFF-1) comes while the app is open, and for half a minute after. It goes on where it was as soon as somebody opens the app.
- When iOS has nothing left to load, it wakes the app to order more, also when it had ended it before. How soon that is, iOS decides, and it takes longer each time. So of a very large order the rest may come only once the app is open again.
- When somebody watched or marked something without the server, the app asks iOS for half a minute later on, to tell it. iOS gives that when it likes, sooner to an app that is opened often, and never to one that was closed by hand. When the server does not answer then, the app asks again. Whoever opens the app has it told at once.

**Check:** on an iPhone, take a film of 3 GB along that it plays as it is, and an album. Switch the screen off at once, wait until they could be here, and open the app without the server: both play to their end. The same with the app opened on mobile data only. Do the same and start a game that needs much memory meanwhile. Do it once more, swipe the app away in the middle, and open it: it goes on. Leave the house in the middle, without mobile data allowed: nothing comes until there is Wi-Fi. Do that with a film in MKV and the app open: that stops as well, and the page says that it waits for Wi-Fi. Start the server anew in the middle of a film, wait until more of it comes, and switch the screen off: it comes to its end. Take a film in MKV along, switch the screen off for five minutes, and open the app: it goes on where it was. Mark a film as a favourite in plane mode, leave the app without closing it, end plane mode, and leave the device alone for a night: in the morning it is a favourite in a browser.

### OFF-6: smaller downloads

- Whatever is taken along can come smaller: the file as it is, which is what comes when nobody chooses, no more than a bitrate, or a quality of one's own (PLY-16) with a codec, the most lines and a bitrate. The same goes for one title, for a season or a playlist, for several titles, and for the next three episodes of a series, where those that come later have the quality of the first ones.
- Before anything comes, the app says what this server makes of it: the codec, the size, and about how much room it takes. Where that is not what was chosen, it says why, in the words of PLY-16. When the server converts nothing for this person, the file comes as it is, and that is said as well.
- A file that is no more than was chosen comes as it is. Of several versions the first one that is no more than that is taken.
- After the first piece it is known what really comes. The codec, the size and the bitrate stay with the title. Where that is not what was promised, such as when the server's owner has switched a codec off since, the app says what came instead.
- Taking the same again in another quality takes the place of what is here. That one plays until the other is here, song by song and episode by episode, also after a restart. Until then both need room. Whoever goes back before that keeps what they have, and nothing is fetched anew.
- Two people with one title in two qualities have two files. In the same quality it is one.
- Songs come with no more than a bitrate, with the steps that music has. There is no quality of one's own for them. Books and audiobooks come as they are.
- What breaks off goes on where it was, also a picture that is converted.
- One tap is still enough where nothing is to be chosen. It takes the quality from the settings. **Download as…** is in the same menus as "Download", for one title and for several, and opens the sheet with all qualities, also for what is here or on its way. Whoever chose to be asked every time gets that sheet with every tap. A book has none of this, and nor has somebody for whom the server makes nothing smaller.
- The sheet lists the file as it is with its size, then only what is smaller, each with about how large it will be, and at the end **Custom…**, a quality of one's own (PLY-16) that begins with what somebody last made for downloads. The page for that says what comes of it before it is used: of one title, or of all videos that were chosen, with the codec and the lines where those are the same of all and the size of them together. Why something else comes is said with the numbers of the video that it is about. Of more than 50 videos it only says what holds for all, and the sheet says the rest once it is used. Of a title by itself, each says how large it really gets and how many lines it has as soon as the server has been asked, because fewer bits do not always mean fewer lines. Until then, and for several titles, it is a guess. Choosing one changes the size on the button and what stays free at once, and a moment later both follow what the server says. Where there is no room, the list is open by itself. "Download" does not begin before it is known what comes: when that is something else than was chosen, the sheet says so and waits for another press. Whoever goes on choosing or goes back before that has nothing come.
- A codec that is switched off on the server stays in the list, with the reason, also where the default is set, which is about no title. An administrator also reads where the switch is. A plain number of bits a second does not call fewer lines a deviation, because that is the server's own way to keep to it.
- What is here says what it is, such as "AV1 · 1080p · 3 Mbps", on On this phone and on its own page, also on that of a season, an album or a playlist, and what is on its way says what it will be. While the server converts, the time that is left goes by how fast it really is.
- When something else came than was chosen, a line below it says so, and one press takes the file as it is instead, with its size on the button. Of a season or a playlist that is only what came as something else, under its own series. The rest stays in the quality that was chosen, and what was taken away stays away. The copy plays until the file is here.
- Each person has a quality on this device in which things come unless they say otherwise, one for videos and one for music: the file as it is, no more than a bitrate, one of their own, or to be asked every time. What they last put together for downloads is remembered apart from the one for watching. The bitrates there end at 20 Mbps, because more makes only the largest films smaller.
- A smaller copy that is here plays from here, also when the server is there. Somebody can have it from the server for this time (PLY-16).
- What was taken along before there was a choice stays as it is, and counts as the file as it is.

**Check:** take a film of 8 Mbit/s along with no more than 2 Mbit/s, and one in AV1, 720p. Read before what comes, and compare it with what is here afterwards. Pull the network out in the middle of each, and end the app. Take the film as it is, and then smaller: it plays all the time, and in the end there is one file. Do that with a season and an album in the middle of playing them. Take the same film as two people in two qualities and in one. Take the next three episodes with 2 Mbit/s, watch one, and look at the one that comes. Do it all as somebody for whom the server converts nothing. Switch HEVC off in the dashboard while a film in HEVC waits for its turn: what comes is H.264, and the app says so. Take the original from there. Do the same with a playlist that has episodes of two series, one of them in HEVC already, after taking one episode away: only what came as H.264 is offered, and nothing else comes. Open "Download as…" for a film, a season, an album, a book and two films that were chosen, on a phone and a tablet, also in large texts. Choose something before the server has answered, and press "Download" at once. Do it again and open Custom, and once more and go back: nothing comes. Open "Download as…" with a keyboard for a film that is here, and choose another quality. Choose Custom there with a codec that is switched off, as an administrator and as somebody else, go back once and use it once, and look for it the next time. Set the quality to be asked every time, and tap "Download" on a film and on a book.

## People

### PPL-1: switch between people

- What is said here about being asked again goes for devices that are shared, such as TVs and computers. On phones and tablets PHN-4 counts.
- Several people can be signed in on one device. Switching takes a few presses, from the picture of the person. That is at the start of the top bar, and in the corner of every other screen, where up from the top of the screen leads to it. It is only missing where something fills the screen: over a photo, a book, a video and the music. On a page that scrolls under it, it goes with the top of the page and comes back with it.
- Over a video it is in "More". The video waits while someone enters a PIN, unless others are watching along.
- With one person signed in, "Who's watching?" is never shown and the app opens on the home screen.
- The page with everyone is also where PINs are set and people are removed. On a TV the buttons for that are below, for whoever has the highlight. At a desk each person has a menu for it: a small button under them shows while the mouse or the highlight is there, and the other button of the mouse, the menu key or holding Enter open it too. Down leads to the button, and Up back. A click on a person is always them, also when the highlight is on that button. On phones and tablets, and in a small window, that page has another form (PHN-27). There someone also finds their own PIN in their profile, in the settings (PHN-35).
- A PIN is optional for each person. With a PIN, nobody gets in as that person without it, also not by signing in again without a password, or by removing them first. Someone the server has signed out can be removed without it.
- The number keys of a remote type the PIN, and digits wherever else there is a keyboard on screen.
- Removing someone also forgets what they chose and searched for on this device. Someone the server has signed out keeps that.
- What someone did just before a switch still happens, but nobody else is told whether it worked.
- Whoever comes to the device later has to say who they are, as at the start. When the app was out of sight, someone with a PIN has to enter it after one minute, and several people are asked who is watching after ten. A trailer that the client opened in another app does not count for its first 15 minutes (TTL-8). When the app stayed in view, only a PIN is asked for: at the first press after ten minutes in which nobody pressed anything and nothing played, a slideshow included. While something plays, that is after four hours, because music and slideshows can go on all night. An episode that follows by itself does not start them again. Keys, words and places sent from a phone count as presses here. What someone plays or shows from their phone does not ask, because they have signed in there. Nothing of the person before shows or sounds until then. One person without a PIN is never asked anything.

**Check:** start the app with one person, and with three. Switch with and without a PIN, from the page of a season, and during a video. Enter the PIN with the number keys once. At a desk, set a PIN for the second of three people and remove it again, once with the mouse alone and once with the keys. Point at someone, press Down, and click without moving the mouse: it is them. With a PIN, hide the app for two minutes, turn the device off and on again, and leave the app in view for a quarter of an hour, once with the first press on the remote and once with it on a phone. Do the same with one person without a PIN, and with a long film running.

### PPL-2: people the server has signed out

- They stay on the list with their name, picture and PIN, marked as signed out. Nobody else is affected.
- Choosing them goes straight to signing in, with them at the top. A password or a code lets them in without their PIN, which stays as it was.
- Someone who forgot their password can have the server write down a PIN and enter it here. That PIN is their password from then on.

**Check:** end someone's sign-in in the dashboard of the server while they are using the client. Sign in again and look at their PIN.

### PPL-3: a server that does not answer, or has moved

- While the server cannot be reached, the client tries again by itself every few seconds. Switching to another person stays possible.
- A server that is still starting answers with status 503, for up to minutes. That counts as one that cannot be reached, and so do the other answers above 501.
- "Find the server" looks for it on the network. When the same server answers at another address, the client asks before it uses that address, because anything on the network can claim to be it. The new address then counts for everyone on that server, and takes the place of one at home where it no longer answers (PPL-7). Back calls the search off at once.
- The page for choosing a server looks for some at home every few seconds, for as long as it is in sight and has found none. After the first few seconds it says that there are none, and one that comes later is listed all the same. A server or the network may still be starting, and some systems ask first whether the client may look around at home (DSK-12).
- A firewall on the computer is no reason to find none, not even one that only lets answers in from those who were asked by name, such as `ufw` on Linux. In most homes every server is listed within two seconds then. Without a firewall it is there at once, as ever. Nobody is asked by themselves in networks that are no home: those of Docker, of virtual machines and of a VPN, not even where the VPN uses the same addresses as the home. When the firewall forbids asking one device, all others are still found. On Windows the servers of every network are found that the PC is in, whichever of its network cards Windows likes best.
- An address can also be entered. One that belongs to a different server is refused, with its name.
- Something else can come to live at the old address, and it refuses everyone. A sign-in only counts as ended when the answer comes from the server it belongs to, by the ID it gives without a sign-in.

**Check:** stop the server, start the client, then start the server and touch nothing. Give the server another address, start the client and choose "Find the server". Do the same from "Add someone", and see that the page for signing in stays. Put another Jellyfin server at the old address: nobody is signed out. Open the client for the first time while the server is off, wait until it says that there is none, and start the server: it is listed without a key press. On Linux, do it with `ufw` switched on and with it switched off, with `ufw deny out to` some other device, and with a VPN connected.

### PPL-4: people with an age limit

- Nothing above their limit shows up anywhere: not in lists, rows, search, genres, people, collections, similar titles or the screensaver.
- The server does the filtering, and mostly knows the person from their sign-in. The request for suggestions (`/Items/Suggestions`) is an exception: without a `userId` it answers with everything. A client that uses it always sends one.

**Check:** sign in as someone with a limit and look for a title above it by name, by genre, by one of its actors and in a collection that holds it.

### PPL-5: settings that follow the person

- What someone has chosen for themselves goes with them to every TV they sign in on: language, clock and dates, the further languages for sound and subtitles, how large everything is on a TV, the typeface, how subtitles look, what happens at intros and credits, loudness, theme songs, the next episode, books and slideshows. It is also back after the app was removed and installed again.
- Not what belongs to the device: bitrates, sound, the picture, the screensaver, the brightness of texts in HDR, and how large everything is at a desk. Nor PINs and sign-ins, what was searched for, the tracks chosen for a series, and how a list was sorted and filtered.
- The newest change wins, setting by setting. A change is sent at once. Those from other TVs arrive when the app starts, when it comes back into view, and when the line to the server is back after an outage. A TV that was offline sends its changes then.
- Nobody is told about any of this. A server that refuses is no error: the TV goes by its own settings.
- The server keeps them in the display preferences of the person: ID `settings`, client `everyfin`, in one entry `settings` of `CustomPrefs`. Its text is JSON with `[value, milliseconds since 1970]` for each setting, with null for what the app starts with. Entries and values a client does not know stay as they are. The zoom level (`display_size`) is a number in percent, but 110 % is called `larger` and 125 % `largest`, because clients from before the levels know only these. The settings of the official apps are elsewhere and are not touched.

**Check:** change the size of the subtitles and the clock on one TV, then start the app on another where the same person is signed in: both are there. Change one of them there, bring the app back into view on the first TV, and see it change. Take the second TV off the network, change something, connect it again: the first TV has it the next time the app comes into view. Remove the app, install it and sign in: everything is as it was.

### PPL-6: signing in with a phone

- Where the server has Quick Connect, its number is the first thing on the page for signing in, in two groups of three. Beside it is a QR code that leads over our page `https://everyfin.org/in`. In any phone's own camera that opens Everyfin where it is installed, and else Jellyfin in the browser with the number filled in (`<server>/web/#/quickconnect?code=<number>`), after a sign-in if nobody is signed in there. One press on "Authorise" signs in the TV.
- On a computer, a phone or a tablet, a button above the QR code opens the same page in the browser there, whose password manager can do the rest. Left from the list of people leads to it. When no browser opens, the address is shown.
- The number stays in sight. The phone may not reach the server at the address the TV uses, the server may have no web client, and people with the app on their phone enter the number there.
- A number that has expired is replaced, and so is the QR code.
- The QR code can let in several people at once. Behind the number it has five more, how the ID of the server begins and the name of the device. Jellyfin's page passes over all of that and signs in one person as before. The app on a phone uses it (PHN-34).
- Beside the code stands how to use it: with any phone, with this app on a phone, or with the number.
- While several people come in, their faces and names take the place of the number. In a small window of a computer they shrink until all of them and the button are in sight. A screen reader says who is there each time somebody comes. The device goes on by itself two seconds after the last of them, or six seconds after one who was not the last, or at once with "Continue". The first one who was chosen on the phone is the one who watches. Whoever is let in later, for as long as the server keeps the numbers (ten minutes), is added within seconds, and a message says so. One person alone goes in at once. Whoever is let in by two phones is there once.
- Nobody brings a PIN along. Whoever had one on this device keeps it, because an administrator may have let them in. The one who watches is in without it this once, and is asked for it the next time. Whoever forgot theirs signs in with their password, which takes the PIN away.
- Beside that are the people the server shows to anyone (`/Users/Public`), for whoever would rather type a password. A space before or after a typed name does not count, because the keyboard of a phone puts one after every word it suggests. They have their pictures, or the first letter of their name in the same colour as in "Who's watching?" (PPL-1). When nobody here is on that server in the end, those pictures do not stay on the device.
- The same kind of QR code stands in About, for the source code. On a phone, on a tablet and in a small window a line there opens that page instead, because nobody can scan their own screen.
- Whoever is signed in on a phone or a tablet signs in a TV with "Sign in a TV", on the sheet under their face. It takes the six digits that the TV shows, on keys as large as those for a channel (PHN-22), all of them in sight at every size. The sixth digit sends the number. A wrong one says so and makes room for the next. An administrator can choose somebody else to be signed in there. The camera reads the code instead, on the same page (PHN-33).
- On a phone, on a tablet with a touchscreen and in a small window none of this comes first. There it goes by PHN-27.

**Check:** sign in on the TV with the camera of a phone from the couch, once with a browser that is signed in and once with one that is not. Do it again with a Jellyfin app on the phone and the number. On a computer, do it in the browser. Look at the list with someone who has a picture and someone who has none, and at the whole page in the largest size. On a phone, open the sheet under your face and sign in a TV by its number, with a wrong one first, held upright and on its side.

### PPL-7: one server with an address at home and one outside

- A server can have several addresses. They belong to the server on this device, not to a person. Settings > Server shows them, says which one is in use, and adds and removes them. The last one stays. Signing in at another address of a server that is known adds that one.
- An address is only taken when the same server answers there, by its ID. There is one for each host: another one for the same host takes the place of the first, and only when someone says so. So the client never goes from `https` to `http` on a host by itself.
- With several addresses, no request goes to any of them before the server has said its ID there, at each start and each time the app comes back into view. All are asked side by side (`/System/Info/Public`, without the sign-in). The first that answers is used. One at home (no dots in the name, a name that is only used at home such as `.local` or `.lan`, or an address of a home network) may answer 0.3 seconds later than the others and still comes first. A server with one address is asked straight away, as ever.
- When the address in use does not answer, the others are asked at once and the client goes on there without a word. Questions that were waiting for an answer are asked again there. What changes something is only sent again when the server cannot have heard it, which is when there was no connection. Opening a channel is asked again as well. The server then counts two viewers of it, so when the first answer still comes, what it opened is given back (`/LiveStreams/Close`). A question without an answer for 2 seconds is reason enough to look. An address that still answers within a second is not left, because the server may only be busy.
- Nobody is moved while the address in use answers, not even home. Someone who is outside gets back to the address at home at the next start, or when the app comes back into view.
- A video, a song or a channel whose line breaks is opened at the new address, at the same place and in the same quality. If it only stops, that takes a second once the new address is known. What still plays from the old one is left alone. The line for events, pictures, books and picture subtitles follow as well. How good videos may be goes by where the server says that the client is, and that is asked again at each address.
- When the server is gone altogether, a question fails as soon as it would with one address, or at most 2 seconds later when the other addresses say nothing.

**Check:** add the address for outside at home. Take the TV to another network, or block the address at home in the router: start the client, and see "Settings > Server" say which one is in use. Block it while a film plays, while a channel plays and while music plays: each goes on by itself. Unblock it: nothing moves until the client was out of view for a moment. Stop the server: the message comes as fast as it did with one address. Enter the address of another Jellyfin server: it is refused with its name.

### PPL-8: watching without a note

- "Don't note what I watch" is in the menu of the person, under "More" over a video, and in the menu of the music. While it is on, the server keeps no place, no watched mark, no day and no count for what this person plays here, its activity log stays empty, and others who are signed in do not see what it is. Someone who may see all devices can still see that the server converts something for this one. In a group, the others see what the group watches (DEV-3). A phone that controls this device is not told what plays, the media controls of the device only say that something does (DEV-5), and what someone sends to another device is noted there (DEV-2).
- It counts for everything that plays or is read: videos, channels, recordings, music, audiobooks, books and comics. The place in a book stays where it was, too.
- Switched on in the middle, it counts for the whole title: what the server noted since it was opened is taken back, down to the day it was last played. That goes for a title that waits as well, such as one that was paused when the app went out of sight, or during an outage. What was noted of a title that is over stays. Of a film in several versions that is not possible, because the server gives the marks of one only. There, what was noted until then stays. Switched off in the middle, it is noted from there on, from the place it is at.
- This client agrees with it. Tracks chosen meanwhile go for what follows (PLY-4) but are not kept for the series, and the pages behind the video do not move on to the next episode (PLY-3). A playlist that is started meanwhile is not among those used last in a car (CAR-1). What this device learned about a file is kept, such as that it cannot play it: that belongs to the TV and names nobody. A favourite, a mark or a playlist that someone sets by hand is still set.
- A sign, an eye with a line through it, stands beside the clock in the top bar, beside the picture of the person elsewhere (and, like that, gone while a page is scrolled under it), with the controls of a video, with the song and in the bar of a book.
- It is for this person on this device, and is not stored. It ends when the app starts again, when the person changes, and after ten minutes out of view, whatever played meanwhile: when the app comes back into view, or before that when something is asked for from elsewhere, such as from a car. Only when something is still on or was left halfway, it goes on with that. So nobody loses their place for weeks.
- People with an age limit do not get it.
- For whoever builds it: a report of any kind makes the server note a title. Without reports it ends a conversion after a minute, a paused one as well. `POST /Sessions/Playing/Ping` with the `playSessionId` every ten seconds keeps it going. At the end, `POST /Sessions/Playing/Stopped` with only `PlaySessionId`, `LiveStreamId` and `Failed`, and no item, ends the conversion and gives back the tuner. A file that the player reads by itself needs neither. To take back what was noted, send a stop with the item and `Failed` but without the play session, so that the stream goes on, then the marks the title had before (`POST /UserItems/{id}/UserData`). The day can only be emptied with `DELETE /UserPlayedItems/{id}`.

**Check:** switch it on and watch ten minutes of a film that the server has to convert, five of them paused. Look at the dashboard of the server from another device meanwhile. Stop: the film is not under "Continue watching", and its page looks as before. Do the same with a channel, a song and a book. Start an episode that was left halfway, watch a minute, switch it on: the old place is back. Do it again, but hide the app and come back before switching it on. Close the app, start it: the sign is gone. On a phone or a tablet, switch it on, play a single song, leave the app and come back after more than ten minutes, when the song is over: the sign is gone. Do it as someone with an age limit: it is not offered.

## Getting around

### NAV-1: every library can be reached

- The top bar scrolls when there are more libraries than fit. The chosen one is always fully visible, and so is the picture of the person, which leads to the others.
- Down from it goes to whatever stands right below: the row of tabs in a library that has one. OK goes straight to the content.

**Check:** with 14 libraries, move to the last one and back. From the last one, press back and then up: "Home" is highlighted and in view. From the middle of the guide, get to the recordings without going back up the list.

### NAV-2: the home screen someone chose

- Shows the rows they chose, in their order. The choice is kept on the server, so it is the same in every client and in the official apps. Libraries they left out of the rows stay out, and hidden ones are gone from everywhere but the settings and the search.
- Someone can have "Continue watching" and "Next up" in one row, which then stands where the first of the two was. It has films, videos and episodes, never whole seasons. A series is in it once, with the episode that was started before the one that is next. What was watched last comes first, by the last episode watched of each series. How long ago a series may have been watched counts here too. The official apps cannot do this and keep their two rows, so the choice is off at first and belongs to the clients that know it.
- A collection, playlist or genre gets a row of its own from the menu on its card, also on the card that shows all of a genre. The row starts at the bottom, and the settings move it anywhere between the others. A song in a playlist starts the playlist there. These rows are kept beside those of the official apps, which do not show them. They take a new name by themselves. Once what they show is deleted, or no longer allowed, they go without a word.
- Someone can have suggestions below all other rows: films and series in turns, like those they watched last, with the reason in the title. Nothing they have seen or started is among them, no title is there twice, and a row with fewer than three is left out. They come after everything else on the page has loaded, and stay the same for the day, also when the client starts again. Libraries that are hidden or left out of the rows have no part in them. They are off at first, because this is another choice the official apps do not know. The suggestions of a library with series have such rows too.
- Rows with nothing in them are not shown. A row that could not load leaves the others alone.
- When something changes, only the rows it belongs in load again. Every row and the page stay where they were, with the highlight on the same title.
- Nothing on a page reloads while a video plays over it. It catches up afterwards.

**Check:** change the rows in the web client and open the app. Stand on the tenth title of the third row, mark a film as watched in the web client, and see that the highlight does not move. Finish an episode, and see the next one in "Next up". Put both rows in one, stop in the middle of a film, then finish an episode of a series: the next episode comes first, then the film. Hold OK on a collection and put it on the home screen, move it to the top, and find it there on another device. Rename it in the web client, then delete it, and go back to the home screen each time. Turn on the suggestions, close the client and open it again: they are the same, and the rows above did not wait for them.

### NAV-3: the highlight is always somewhere

- There is always something highlighted, also while a page loads, when it is empty, and when loading failed. Coming back to a page puts it on what was opened from there. After an episode that was played, that is the one to go on with (PLY-3).
- A row starts at the title it is about, such as the episode to watch, with the highlight in sight, however far along that is. It comes back at the title the remote was on last, also when it had scrolled away and has to load again. The episodes of each season have a place of their own.
- What loads or changes behind another page, a menu or a question never takes the highlight from it.
- Whatever failed to load says why, and OK tries again. Rows, lists and pictures try again by themselves while the server cannot be reached, each on its own, also when the others are there.
- OK pressed twice in a row opens a page once. The second press does not count for the page it has opened, such as for its button to play. That goes for the person chosen in "Who's watching?" as well. Whoever goes on pressing means it, and typing with the keys on the screen is never taken for a double press.
- On a TV from Samsung or LG, Back never closes the client by itself. Where there is nothing left to go back to, it asks first. On Android TV it leaves there without asking, as every other app does (ATV-1), and on a computer it does nothing there (DSK-1).

**Check:** open an empty library, one with filters that match nothing, and one while the server is off. Turn the server on again. In each case go down, up and back. Unplug the server while a long list and its pictures load, plug it in again, and wait. On a Samsung TV, press back on every screen until it asks, also on "Who's watching?". Open a series whose next episode is the eleventh: the row of episodes starts there. Go on to the fourteenth, down until the row is gone, and back up. Look at another season and come back. Press OK twice quickly on a film: its page opens and nothing plays.

### NAV-4: the search

- Looks for everything at once, in a row for each kind. Of a programme on TV only the next showing is listed.
- From a library it first looks in that library, and "Everywhere" is one step away with the same words.
- Before anything is typed it offers earlier searches, which stay on the device and belong to the person, and some titles.

**Check:** search for part of a title from a library that does not have it, then everywhere. Switch to someone else and see that the earlier searches are theirs.

### NAV-5: names that are too long

- A name that does not fit under its card ends in dots. Under the card with the highlight it runs past once someone has rested there for a second: slowly to its end, where it waits a moment, and back to its start. After that it is still again. The line below it, such as the name of an episode, does the same, and so does the highlighted choice of a menu: the name of a file or a track says what it is at its end.
- Only what does not fit moves, and only where the highlight is. A name starts where it is read from: one in Arabic at the right, also in an app in English.
- Nothing moves with a screen reader, or when the device asks for less movement.

**Check:** rest on a film with a long name in a row and in a library, and read it to its end. Go to the next card halfway: the first one shows its start again. Stay on a card for a minute and see that nothing moves any more. Search for subtitles and rest on a result with a long name. Do the same with the screen reader on.

## Titles and lists

### TTL-1: choose before playing

- A film or episode with several versions, audio tracks or subtitles offers them on its page. What nobody chose is left to the server, which knows the languages of the person, but for the two points below. The page of an episode shows what was chosen for its series (PLY-4).
- In a list of tracks, here and during the video, those in the languages of this person and in the language that is on come first. None is hidden. Audio that the server has to convert says so, and so do subtitles that it draws into the picture.
- Each version has tracks and a resume point of its own. Choosing another one forgets the tracks that were chosen, and "Resume" goes on where that version was left.
- The page starts with the version that was watched last.
- When nobody chose the audio, and the server's own choice is surround sound that it has to convert, a track in the same language with as much surround sound that this device plays by itself comes first. The page shows it from the start. A commentary or a description is never taken, and neither is a track without a language. What someone picked for this video before stays.
- When nobody chose a version and none was left halfway, and this device cannot show the picture of the main one, the largest version it can show comes first. It has to be the same film: another cut, or one in 3D, is never taken.

**Check:** take a film in two versions with several tracks each. Choose a track, then the other version, and play. Leave it halfway, open the page again, and see that both the version and the place are right. Take a film with 30 subtitles and one with DTS or TrueHD, and look at the lists. Take one that has TrueHD first and Dolby in the same language, and see that Dolby is shown and heard. On a TV without 4K, open a film in 4K and 1080p, and see that it starts with 1080p.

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
- A series whose first episodes are missing starts at the first one that is there. One that was watched to its end starts there again, and at a special only when it has nothing else.
- A series in a collection starts there as well when the whole collection is played. In a library or a genre that is played, the specials of each series come after its last season. Asked for all episodes by name, the server puts them first.

**Check:** open a series with a gap in a season and an episode that has not aired yet. Play the episode before the gap to its end. Mark a whole series with specials as watched, and press play. Play a collection and a library that begin with such a series.

### TTL-5: playlists

- Playing starts at the chosen entry and goes on in the order of the list.
- The same title can be in a list more than once. Moving or removing one of them leaves the others alone. The server cannot tell them apart, so the client takes all of them out and puts each one that stays in its place again.
- A list can hold titles that the person changing it may not see. They stay in it, for everyone who can see them. So the client never writes a whole list: the server would delete what is hidden from the person who writes it.
- Entries are moved with the arrow keys. Back puts the entry where it came from.
- Someone who can see a list but not change it is not offered any changes. Only its maker can share it with people one by one.

**Check:** put a song in a list twice, move the second one to the top and remove the first. Share a private list with one person, let them change it, then take that back. Do the first again as someone with an age limit, in a list with a film above it between the two, and see as its maker that the film is still there.

### TTL-6: collections

- What is in a collection is shown and played in the order of the collection. When there are several kinds of titles, each has a row of its own.

**Check:** give a collection an order of its own in the web client, with films and a series. Look at it and play it.

### TTL-7: long lists

- A list of 10,000 titles opens as fast as one of a hundred, and holding a key moves through it without waiting for pictures.
- The letters beside a list are reached with right from its last column. They follow the name without "The", as the server sorts it. In the order of names, a letter goes to its first title, also from Z to A, and the whole list stays there to go on in both directions. In any other order, and where folders come first, it shows only the titles with that letter, and choosing it again shows everything.
- A random order stays the same while scrolling and while going to a title and back. "Play all" plays the order on the screen.
- Lists of films and series can pick for someone who cannot decide. "Surprise me", beside "Shuffle", opens the page of one title at random, within the filters that are on. What this person has not seen comes first, and it is never the same title twice in a row.
- The order and the filters of each library are remembered. The order is shared with the official apps. A filter that is on is always visible, and an empty list offers to clear it.
- Choices such as genres and years come from what is in the list. The server only knows the years and age ratings of one library at a time, so a list across libraries asks each of them.

**Check:** choose M beside a large library, press left, and go up into the titles with L. Turn the order around and do it again. Sort by rating, choose M, and choose it again. Sort a large library at random, go down fifty rows, open a title and go back. Sort by rating, leave the app and open it again. On the page of a studio, filter by year. Filter films by a genre and have yourself surprised five times.

### TTL-8: trailers

- The page of a title has a button for its trailer. It plays the one on the server, if there is one.
- Otherwise it opens the first one on YouTube, in the YouTube app of the device or else in its browser. Android TV has the app only, and opens no other page either. Nothing goes there before someone presses the button. When nothing opens, the client shows a short address to type on a phone.
- On a device where the client cannot open other apps there is no button, only the address in what the page has to say about the title.
- Whoever comes back from such a trailer within 15 minutes is not asked for a PIN, or who is watching. When nothing opened, going away counts as usual (PPL-1).

**Check:** press the button of a film with a trailer on the server, and of one with a link only. Watch the second for two minutes as someone with a PIN, go back, and press a key. Press the button without the internet.

### TTL-9: how good the picture is

- The line of facts under a title has one word for the size of the picture and one for its colours: "4K" and "Dolby Vision". It says what the chosen version is, not what this device makes of it.
- The words are HDR10, HDR10+, HLG and Dolby Vision. With several in one file it is Dolby Vision, whatever else is inside. "HDR" alone is for files that are HDR and break the rules of their kind, and for servers that do not tell the kinds apart. A film in 3D is called that, and never HDR for it.
- Cards in rows and lists do not have these words.
- About says which kinds of HDR the screen of this device shows.

**Check:** open a film in each kind, one with Dolby Vision and HDR10+ in one file, and one in ordinary colours. Choose another version of a film that has two. Compare the line in About with the specifications of the device.

## Finding what is not there

With Seerr, which whoever runs the server sets up beside it, people ask for films and series that the library does not have. Clients call it "Discover" and "Requests"; the name Seerr appears only where it is connected.

### REQ-1: nothing without it

- Without Seerr there is one row in the settings, and nothing else: no page, no row, no button, and no question to any address before someone opens that row.
- It needs no plugin on the Jellyfin server and never a key of the administrator.
- Someone can leave it for themselves or for everyone on the device. What was requested stays requested. Who left it for themselves only comes back by connecting themselves, also after somebody else has left for everyone and connected again.

**Check:** sign in on a server without Seerr and watch what the device asks for: nothing goes to port 5055. Connect, then disconnect for everyone, and start again.

### REQ-2: connecting without typing

- The client looks at port 5055 of the host of the Jellyfin server and of the address that server gives for itself, over http and https, and offers what it finds. Only otherwise does someone type an address.
- It signs in through Quick Connect and approves the code itself, with the sign-in of the person who is active. Nobody sees a code. When Quick Connect is off, or Seerr is older than 3.4, it asks for the Jellyfin password once and does not keep it.
- Afterwards it checks that the account there belongs to this person on this server. A service that is not Seerr, one for another kind of server, and one for another Jellyfin server each get their own message.
- The address belongs to the Jellyfin server on this device. When it no longer answers, the client looks once more on the host of the server, and an address can be entered without disconnecting first.

**Check:** connect on a server with Seerr without typing anything. Turn Quick Connect off and connect as someone else. Enter the address of a Jellyfin server, and that of a Seerr that belongs to another one.

### REQ-3: everyone is themselves

- Session, rights, limits, requests and everything loaded belong to the person. After switching, nothing of the one before is on the screen.
- When a session has ended, the client signs in again by itself, once, however many questions were waiting. Seerr says the same for an ended session and for a missing right, so the client asks who it is before it says anything. When Seerr is reached over http, it does so only while the server is reached on the same host and over http too. Otherwise it asks the person to sign in again, because on another network a stranger may have the address that Seerr has at home.
- Others on the device are signed in by themselves only when Seerr is on the host of the Jellyfin server, and not over http when that server is reached over https. Everywhere else each person agrees once, because whoever answers there could take over their account.
- Signing out or removing a person ends their session there and deletes it here. A session is never sent to another address and never stands in a report.
- What one person asked for is never reported to the next one, also when the answer comes after switching.

**Check:** request something as one person, switch to another, and look at the page of that title and at "Your requests". End the session in Seerr and open Discover. End it again, with Seerr at an address at home and the server only reachable from outside: Discover asks to sign in again, and the server is asked to approve nothing. Remove a person and look at what is stored.

### REQ-4: people with an age limit do not get it

- Seerr knows nothing of the limits of Jellyfin. Whoever has a highest rating, blocked or allowed tags, or blocked titles without a rating gets no page, no row and no button. The settings say why, and no other place does.
- Until the limits of a person are known, nothing from outside the library is shown.
- A limit that is set later counts at once: the page goes, and what is open from outside the library closes.

**Check:** sign in as someone with a limit, search for a film the library does not have, and open the settings. Give someone who is connected a limit, and see the page go.

### REQ-5: the library first

- There is one search. What the library has comes first and no later than without Seerr, and one last row, "Not in your library", has the rest.
- That row leaves out what the rows above show, what is there or partly there, and what is blocked. Titles are the same by kind and number, never by name.
- From a library of films it has only films, from one of series only series, from others there is no such row.
- When Seerr does not answer, one line says so, and OK tries again. When the server itself does not answer, that is what the page says, and nothing is called "not in your library".

**Check:** search for a name of which the library has one film and the world has ten. Stop Seerr and search again: the library's rows come as fast as before. Search from the library of series.

### REQ-6: how it stands, in plain words

- Cards everywhere use the same words: Requested, On its way, Partly there, Arrived, Declined, Not passed on. "On its way" is only said of something that is being downloaded, not of what was approved. The list of requests has more room: there it is "Waiting for approval" or "Approved" instead of "Requested", and a download has its percentage.
- A small sign on the card says the same. What a request changed shows on every card of that title, also on pages further back.
- How it stands with a request for seasons is about those seasons. A series can be complete, and its specials or a season that was requested since still wait.
- The page of a title says in one sentence what happens next, always in the same place. While something is under way it asks every 30 seconds, and only while it is in front.
- A title that is in the library after all opens the ordinary page. It is found by its number at TMDB, and where the library lacks that, by the item Seerr names. Only when the server does not hand that one out is it in a library this person cannot see. When it arrives while its page is open, the page says so and offers to open it.

**Check:** look at one title each that is free, waiting, approved, loading, declined, failed, blocked, and in a library this person cannot see. Request the new season of a series the library has all of, and look at the list of requests before and after approving it.

### REQ-7: requesting

- At most one question, and only when there is something to choose or the request cannot be taken back because nobody has to approve it. 4K is only offered where both the server and the person can.
- For a film that is in the library, the menu of its page offers it in 4K under the same rules, and there it can be taken back as well.
- Limits are shown before someone presses. With none left there is no button, but the day the next one is possible.
- Every refusal has its reason. Without an answer the client looks how it stands before it says that anything failed. Pressing twice asks once.
- The highlight stays. One's own request can be taken back as long as it waits.
- On a phone, what one probably wants is the white button over the whole line: requesting it, or a yes to it for whoever decides. Taking a request back never is.

**Check:** request a film as someone who needs approval, take it back, and request it again. Do it as someone who does not. Use up a limit. Pull the plug of Seerr just after pressing.

### REQ-8: seasons

- Nothing is ticked beforehand. Seasons that are there, partly there or requested are marked and cannot be ticked. Specials come last and only where the server takes them.
- The limit is kept while ticking, because Seerr refuses a request that is too large as a whole.
- More seasons for a request that still waits are added to it.
- On the page of a series in the library, the row of seasons ends with how many more can be requested, or else with how it stands with those that were. OK opens the same choice. What the library has counts as there, whatever Seerr knows.
- On a phone they are chosen on a sheet. How many seasons and episodes that is stands above its button, which is always in sight.

**Check:** request two seasons of a series that has five, with three left. Add another before it is approved, and see one request. Open a series of which the library has two seasons.

### REQ-9: deciding

- Whoever may decide sees on the tab how many requests wait. OK on one that waits asks, with who would like what, and since when. Approving is the first answer, so that it takes two presses. Afterwards the card is gone at once and the next one has the highlight, also while the list is still asked for.
- The page of a title and the menu of its card offer the same. Where a request is only about some seasons, or about 4K, the button says so.
- What someone else decided meanwhile is said, and it is asked for again. When the answer never came, the request still waits.
- Everyone else sees on the page of a title only that somebody requested it, and not who.

**Check:** let three people request something and decide on all three from the couch. Decide one in the browser first, then the same one on the TV. Look at the page of a title that waits as someone who does not decide.

### REQ-10: from what is there to what is not

- The pages of films, series, people and collections end with a row "Not in your library". For a film it has the rest of its collection and then what is similar, for a series what is similar, for a person what else they are in, for a collection the films it lacks. It has 20 titles at most, and none that are there, partly there or blocked. Seerr knows nothing about a library that is not switched on there, or about what came since it last looked, so our own server is asked for each of them as well.
- It is asked for when someone goes down to the rows of the page, once everything else is there, because our own server has to look for each of its titles by name. Whoever only presses "Play" costs it nothing. Where there is nothing else to go down to, it does not wait for that. When it cannot be had or is empty, it is left out without a word, and it goes when this person is no longer connected.

**Check:** open a film and leave the highlight on "Play": the server is not asked to look for anything. Go down: the row comes at the end, and nothing above it moves. Open a film of a collection that is not complete, and an actor. Switch the library of films off in Seerr and take away what it knows about one of them: that one is still not called missing. Stop Seerr and open them again: everything else is as it was.

### REQ-11: pictures

- They come through Seerr whenever it hands them on, so that a TV without internet has them and nobody outside learns what is looked at. Only otherwise do they come from the picture service on the internet, and the settings tell whoever runs the server how to change that. It hands them on only when what comes is a picture: a proxy may let the API through and answer everything else with its page to sign in at.

**Check:** with image caching on and off in Seerr, look at what the device asks for. Put a proxy in front of it that sends everything outside `/api/` to another page: there are pictures all the same. Take the internet away from the device.

### REQ-12: looking around

- Whoever is connected has a page "Discover" beside the libraries. It stays while Seerr is away and while someone is signed out, and then says so and leads to signing in, because a page that comes and goes would move the others.
- First comes what waits for approval, for those who may decide and only while there is something. Then what this person requested: what arrived in the last 14 days, what is on its way, approved or waiting, what was declined in the last 14 days, and what could not be passed on. Then the rows that whoever runs Seerr set up, in their order and under their names.
- Everything the page needs that does not depend on another answer is asked for together, and what waits as well once it is known that something does. A row of titles loads when someone gets near it. The rows of requests are there as soon as the requests are, and the names of their titles follow.
- A row that is slow or fails holds up no other, apart from the names of genres: what stands below those waits for them, so that nothing on the screen moves. What waits for approval can take 20 seconds, because Seerr first asks everything that downloads for it.
- Titles that the library has keep their place, have a sign that says so, and open the ordinary page. When Seerr is set to hide them, or what is requested, they are left out.
- Whoever comes back finds the page as it was, with the highlight where it was. After ten minutes it is renewed, while the old rows can still be used.
- Under a finger and in a small window the page begins with its rows. The title above them on a TV would say what nobody is at.

**Check:** switch a row off in Seerr, add one, and change the order. Open Discover as someone who decides and as someone who does not. Go to the end of a row, open a title there, and come back. Stop Radarr and see the other rows come at once. Delay every answer of Seerr by 200 ms: the first cards come after three of them, not after one for each row.

### REQ-13: the list of requests

- The rows of requests on Discover always end with "Show all". It opens a list of what waits, one of everything, and one's own. Only whoever decides has the first, and only whoever may see the requests of others in Seerr has the second. Someone who has just their own finds no tabs.
- A line has the picture and name of the title, the year or the seasons that were requested, whether it is about 4K, how it stands, and since when. Except among one's own it also has who requested it.
- What the row has is there at once, and is asked for again behind it. The answers of Seerr have only numbers for titles, so their names follow a few at a time, from the highlight outwards. Someone who goes far does not wait for the names of the lines in between, and a slow one holds up no other. A bar holds the place of each, and one that could not be had is asked for again when someone gets there. Once the list is closed, nothing more is asked for it.
- For whoever decides, OK on one that waits asks as in REQ-9. On everything else it opens the page of the title. What was decided leaves the list of what waits at once, and the next one has the highlight, until it says that nothing waits. In the other lists it stays where it is and says what became of it.
- What was taken back leaves every list. The highlight stays on its request when others come or go around it.
- On a narrow page, how it stands is below the name.

**Check:** open it from both rows as someone who decides, as someone who may only see requests, and as someone who may do neither. Decide on everything that waits without leaving the list. Take back one of your own from the menu of its line. Request something in the browser meanwhile, and see that the highlight stays. With fifty requests or more, hold down as far as it goes: the lines around the highlight have their names first.

## Photos and books

### PHO-1: looking at photos

- Opens at the chosen photo and goes through everything in that folder or list, videos included. On the way back the highlight is on the photo shown last.
- An album of 5,000 photos opens as fast as one of ten. Only the photo on screen and the ones beside it are in memory, at the size of the screen.
- While a key is held only the numbers run. Photos load again when it is let go.
- Holding select comes closer. The arrows then look around, and Back shows all of the photo before it leaves.
- The time a photo was taken is the time on the camera. It is not converted.
- When the server is away the screen says so, and the photo comes by itself once it is back. Only a photo that really is broken is called that.

**Check:** open the last photo of an album with thousands, hold left for ten seconds, let go, and go back. Come closer to a photo taken with the camera on its side. Turn the server off, go three photos on, and turn it on again.

### PHO-2: the slideshow

- The time for each photo is a choice. When the next one is slow to load, the one before it stays until it is there.
- Videos play to their end, and the slideshow goes on after them. Leaving a video in the middle ends the slideshow.
- A photo that is broken or a video that cannot be played is passed over after a second. Someone who may not play videos sees their picture instead.
- Shuffled, every photo comes once before any comes again.
- It waits while a menu is open, while the client is out of sight and while the server is away. The photo on screen stays until then.

**Check:** start a slideshow in an album with a video. Pause it, go back one photo, and carry on. Change the time while it runs. Turn the server off and on again.

### BKS-1: reading on where someone stopped

- The place goes to the server at every page, in the units of the official app, so that a book can be carried on there: for a text the share read so far times 10,000,000, for a comic the number of the page, counted from 0, times 10,000.
- The share read is counted as the official app does, in steps of 1,024 characters that start anew in every file of the book.
- Going on past the last page offers the next one of the series. A book is finished when someone reads up to its end, not when they only look at the last page. The server never marks it by itself.
- While music plays, the place is saved without telling the server that something else is playing. Otherwise the music would disappear from the other devices.

**Check:** read a few pages in this client, open the book in the web client, and the other way round. Pull the plug in the middle of a book. Finish a comic that has a next issue. Read while music plays, and look at the dashboard.

### BKS-2: pages of text

- Turn with left and right, and with the channel keys. In a book read from right to left, left goes on. Holding a key runs through the pages.
- Which way the pages go comes from the book, and which way the lines run from its language. In a Japanese novel left goes on, but its lines run from left to right.
- The size of the text, its colours and one or two columns are choices of the person. After a change the same words are still on the page.
- No line is ever cut in half, and a heading is never the last thing on a page.
- The contents open at the chapter on screen. A line above the buttons goes anywhere in the book, and says which chapter that is before it goes there.
- A file inside the book that is broken is passed over.

**Check:** change the size of the text in the middle of a long chapter, five times in each direction. Read a book in Arabic or Hebrew, and one in Japanese.

### BKS-3: comics

- One page, two pages, or as wide as the screen and gone down bit by bit. With two pages, the cover and pages that are already double stand alone.
- The direction comes from the comic if it says so. A choice counts for the whole series, because few comics say so.
- Long strips made for phones are shown narrower than the screen, and gone down bit by bit in every view.
- Pages are sorted the way people number them, so that page 2 comes before page 10.
- A page that is broken says so and can be turned past. When the server is away the page comes by itself once it is back.

**Check:** read a comic with double pages in all three views. Set a series to right to left and open another issue. Open a strip.

### BKS-4: books that cannot be opened

- A book that is damaged, locked by a shop, too large or of a kind the client has no reader for says which of these it is. It never leaves an empty screen. The same goes for a comic whose pictures are of a kind that cannot be shown.

**Check:** open a book from a shop with copy protection, a PDF, and an EPUB that was cut short.

### BKS-5: audiobooks

- The files of one audiobook follow each other by themselves, each with its own place to carry on from.
- An M4B file is an M4A file by another name. A client that plays the one tells the server that it plays the other, so that nothing has to be converted.
- The page of an audiobook lists its other files and its chapters. Choosing a chapter plays from there.
- The screen of what is playing has the chapters too, when there are several, and the speed. An audiobook hands its speed on to the audiobooks after it, a video to the videos after it, and songs always play at the normal one.

**Check:** play the second file of an audiobook to its end. Stop in the middle of a chapter, and carry on from the home screen. Go to another chapter while it plays, and make it faster. Play a film and a song after it.

## Around the titles

### ENV-1: the screensaver

- Starts after a few minutes without a key press, with pictures from the library or a clock. It can be turned off.
- For dark rooms it can be dimmed to 60 or 30 %, and that goes for everything it shows, also for what music is playing. Or it is a black screen: nothing at all until a key is pressed, not even what is playing or a message.
- Nothing stays in the same place for long, so that no part of the screen burns in.
- Stays away while a video or a slideshow is running, and comes when the video is paused. A slideshow that stands still, because it has one photo only or the server is away, does not count as running.
- Comes later over something that is read, however short a time was chosen: ten minutes after the last key in a book, a comic, a page of long text or the page with the number for signing in, five in lyrics. Not never, because people leave a book lying open.
- Any key ends it and does nothing else. The keys for playing and pausing also do their work when something is playing.
- Shows only pictures suitable for all ages unless someone chooses otherwise, because anyone may be in the room.
- Does not keep the screensaver of the device itself away. Only a running video does, and on Android TV music and a running slideshow as well (ATV-4).
- On a computer it only comes in full screen (DSK-9).

**Check:** set it to one minute. Wait on the home screen, on a paused film, during a film, during music, in lyrics and in a book. End it with an arrow, and see that the highlight has not moved. Dim it to 30 % and look at a picture and at music in the dark. Choose the black screen and start music: nothing shows, and the first key only brings the page back. Leave it on until the device's own takes over.

### ENV-2: theme songs and videos

- Off until someone turns them on. Songs and videos are separate choices.
- A theme starts softly a moment after someone stays on the page of a title. It plays once, and goes on while they move between pages of the same title.
- It never plays over what someone chose to play, and makes way for it at once.

**Check:** open a series with a theme, one of its seasons, and go back. Open another title. Start an episode while the theme plays, and a page with a theme while music plays.

### ENV-3: language, dates and times

- Follows the language and country of the device until someone chooses for themselves. The choice belongs to the person.
- A text that has not been translated is shown in English, never as a key.
- Texts call the device what it is: a TV, a computer, or else a device. Where they say what to press, they name what people have in front of them there: OK on a remote, Enter and the mouse on a computer. No text on a computer speaks of a TV or a remote, except where television is meant.
- Numbers of things use the plural forms of the language. Dates, times and numbers are written its way.
- In a language read from right to left the whole layout mirrors, and left and right on the remote follow what is on screen. A video and its time line stay as they are.

**Check:** set the device to a language there are no texts for, and one that is only half translated. Set it to one read from right to left, and move through the home screen, a page of a title, the search and a video. On a computer, open Favourites with nothing in it, the settings, About and "Manage people", and look for a TV or a remote in the texts.

### ENV-4: the right time

- The clock of a TV can be off by hours, and starts in 1970 on one that is kept off the internet. So the time comes from the server, out of the `Date` header of every answer, and counts for everything: the clock in the corner, "ends at", the guide, and when a book was last read. Until the first answer it is that of the device.
- How long something took is measured with a clock that goes on evenly, also while the device sleeps, because the device can put its time of day right at any moment. Nobody is asked for a PIN or "Still watching?" only because of that, and no video starts over.
- The server does not tell in which time zone anyone is, so that comes from the device. Only when the device says UTC, or its own clock is off by five minutes or more, there is a row for the time zone in the settings for the display. It offers places, and knows when summer time begins and ends there. On Windows there is never one, because no program can have a time zone of its own there.
- A certificate is not valid yet in 1970. When the device is in an earlier year than the client itself, the client says that the clock is wrong instead of blaming the server.

**Check:** set the device to yesterday, or keep one without a clock of its own off the internet and pull its plug. Start the client: the time is right as soon as there is something from the server, and right for another place once that is chosen. With the right time on the device, there is no such row. Put the clock right during a film, on a page with someone who has a PIN, and see that nothing happens.

### ENV-5: pictures that have been here before

- Posters, logos, backdrops and faces are kept on the device, where no other app gets at them. The next start shows them at once, however slow the way to the server is. A picture that has changed has another address (its `tag`), so nothing old is ever shown.
- They take 200 MB at most. Those that nobody has looked at for longest go first.
- Photos in full size and the pictures of the screensaver are not kept, because they would push out all others.
- The pictures of a server go when the last person on it is removed from the device.
- A file that is damaged is fetched again, and a full disk only means that pictures come from the server each time.

**Check:** open the first screen, slow the way to the server down to 1 Mbps, and start the client again: the posters are there as soon as the titles. Change a poster on the server, and see the new one. Remove the only person on a server, and see that the folder is gone.

### ENV-6: zoom levels

- Everything on the screen can be drawn smaller or larger in levels, as in a browser: texts, pictures and buttons alike. The levels are 60, 70, 80, 90, 100, 110, 125, 150, 175, 200, 250 and 300 %. A choice works at once.
- On a TV, 100 % is a page 1280 units wide, however many pixels the TV has. The level belongs to the person and follows them (PPL-5). The levels of a TV begin at 80 %, because texts have to be readable from the sofa. Until someone chooses, it is 100 %.
- At a desk, where people sit right in front of the screen, 100 % is one unit for each point of the screen, so that a larger window shows more. The level belongs to the computer, whoever uses it.
- Until someone chooses a level at a desk, it is "Automatic": 100 % up to a window of 1280 by 800 points, and more in a larger one, but less than the window grows. That is 125 % in one of 1920 by 1080, 150 % in 2560 by 1440 and 200 % in 3840 by 2160. Where the device is set to draw all texts larger, it is as much larger (PHN-3). A level that someone chose stays the same in every window.
- A phone or a tablet begins at "Automatic" too, and that is 100 % there.
- The settings show the level and offer only those that make a difference on this screen. On a TV a page has at least 1000 by 563 units, because with fewer, summaries and rows make way for each other. That makes 125 % the highest level there. Everywhere else a page gets by with 320 by 320 and takes another form (PHN-1), so the highest level depends on the size of the window or the screen.
- With a keyboard, Ctrl or Cmd with plus and minus goes a level up or down, and with 0 back to what it was at the beginning, on any device and on every screen, also over a video and in a menu. The level then shows in the corner for a moment. Without Ctrl these keys do what they did, such as typing the number of a channel.
- What someone chose stays chosen when the window gets too small for it. Everything is then as large as fits, and as chosen once there is room again.
- Nothing is cut off at any level. With less room fewer cards stand beside each other, and large pictures make way for the words beside them. Buttons that do not fit beside the name of a list go below it. With more room, rows and descriptions get no wider than can be read across.
- The highlight stays on what it was on when the level changes. A book and lyrics without times stay at the same words, also when the level changes while they load.
- Subtitles belong to the picture. A lower level never makes them smaller than on a TV at 100 %, and in a window they are as large as the picture asks for, at any level that leaves a page as large as on a TV. A higher level than that makes them grow with everything else. They break at the same words at every level, and have a size of their own on top of that.

**Check:** on a TV, choose the lowest and the highest level. Go through the home screen, a library, all films of a genre, a page of a title, a season, the search, the guide, the page of a series recording, a song with lyrics, the controls over a video and all settings, and look for texts that are cut off or too small to read from the sofa. Change to another person and back. On a computer, do the same in a small window and on a full wide screen. Press Ctrl with plus, minus and 0 on the guide, over a video and in a menu: the highlight stays and the video goes on. In the guide, point first at something at the bottom right. Type a channel number with a 0 and a dash in it. Choose 150 %, make the window as small as it goes and large again, and sign in as someone else: it is still 150 %. Choose "Automatic", and let the window fill the screen, at each resolution and scale that the screen has: texts can be read from the chair. Set the texts of the desktop to be larger: those of the app are too.

### ENV-7: a typeface that is easier to read

- Everything on the screen is written in the ordinary typeface or in one that is easier to read, which keeps letters such as I, l and 1 or O and 0 well apart. The choice belongs to the person, follows them to their other TVs and works at once.
- It holds for the guide, lyrics, books and subtitles as well. Subtitles that are pictures stay as they are.
- Nothing is cut off in it, at any level of ENV-6.

**Check:** choose Settings > Display > Typeface > "Easier to read": the settings change at once and the highlight stays. Go through the home screen, a page of a title, the guide, a song with lyrics, a book and a video with subtitles, also at the highest level. Change to another person and back.

### ENV-8: the icon of the app

- The icon is three fins in the water, one inside the other, at sunset. No launcher cuts off a fin, whether it makes the icon round, square or something between. Where a system paints all icons in one colour, the fins and the waves stay apart.
- Settings > Display > App icon has it in six sets of colours: Sunset, Sea green, Moonlight, Coral reef, Jellyfin blue and Bright. They are large there, all in sight at once, each with its name, and the present one is marked. Where a page is too small for all, it opens with the present one in sight. One press or touch is all it takes, and the page stays as it is. A screen reader says the name, and which one it is.
- The choice belongs to the device and not to a person. It is still there after a new start and after a new version. An icon that the device refuses is not marked, and the app says so.
- What has the icon that was chosen:

| Device | Where |
| --- | --- |
| Android phones and tablets | On the home screen, among all apps and, except on Android 7, in the list of open ones, within a few seconds. An icon that somebody has put on the home screen stays where it is. The app stays open, and music goes on. Where Android speaks of the app itself, as in its settings, it is the one that the app came with |
| Android TV, Google TV, Fire TV | On the start page, as the icon and as the wide picture, both with the name. Some start pages show it only after the TV was off, and the page says so |
| iPhone, iPad | Everywhere that iOS shows the app. iOS says so itself, and wants an "OK" for that |
| Mac | In the Dock and with Cmd+Tab, while the app is open. Everywhere else it stays the one that it came with, and so does the app itself for as long as it is closed |
| Windows | On the window, on the taskbar and in the Start menu, for good. An app that was pinned to the taskbar keeps the icon it had then, until somebody pins it again. The page says so. The program itself keeps the one that it came with |
| Linux, on X11 | On the window and wherever the desktop shows that, while the app is open. A desktop that has the app in its menu may go on showing the first one, on the taskbar or everywhere, and the page says so |
| Linux, in GNOME and on Wayland | Nowhere. The desktop takes the icon from what is installed, so the settings have no such page |
| TVs from Samsung and LG | Nowhere, for the same reason |

**Check:** put the app on the home screen, choose Settings > Display > App icon and another one: the app stays open on that page, and the home screen has the new one. Start it from there. Do it again while music plays: nothing is heard of it. Install the same version once more: the icon is still the chosen one, and "opens again after an update" (VER-2) still holds. On a phone switch on icons in one colour: three fins can be told apart. On Windows look at the window, the taskbar and the Start menu, start the app anew and look again. On a Mac quit the app: the Dock has the first one again, and `codesign --verify` finds nothing wrong. Go through the six with a remote, a mouse, a finger and a screen reader. Choose Bright, make the window as low as it goes and open the page again: Bright and its name are in sight.

### ENV-9: black is black

- The background of every page is black (#000000), on every device and without a setting, because the pixels of many screens are off there. Any other colour is a grey that can be seen in a dark room.
- What fades into the page ends in the same black: pictures behind words, the shade under a dialog, and what is around a video.
- From the press on the icon of the app until the first page there is no step in the colour, wherever the app itself says what is shown until then.
- Cards, panels, dialogs and menus stand out from it without a line around them.

**Check:** in a dark room, on a TV with OLED, start the app and look at the page for choosing a server: the screen is as dark around the words as when it is off. Go through the home screen, the page of a film, the guide, the settings and a dialog: no edge shows where a picture ends, and every panel can be told from the page. In a picture taken of the app itself, an empty corner is #000000 on each kind of device. Start it once more and watch for a flash or a change of the dark.

## Several devices

### DEV-1: being controlled from a phone

- The client tells the server what it can do, and tells it again after every new connection. Without that, phones do not list it.
- It does everything it says it can: play, add to the queue, pause, seek, next and previous, tracks, quality, volume, repeat, shuffle, the arrow keys, text into the field that is open, opening a page, going home, and messages.
- The state it reports is right within a second of a change, so that the buttons on the phone are.
- It opens its guide when a phone asks for that, where there is live TV.
- What someone else changes is shown to whoever is watching, such as the volume. What cannot be done is explained on the screen.
- A page sent from a phone never opens in front of a video, and never plays anything, not even the page of a channel. The next one takes its place, so that Back leads to where someone was before.
- A message without a time stays until someone presses OK or Back, also when the video behind it ends meanwhile. No page sent from a phone covers it. One with a time goes by itself.

**Check:** control the client from the official app on a phone. Use every button there. Send a film that the person signed in here may not watch. Browse on the phone while a film plays here, and again on the first screen: open a channel, a programme that is on and a few films there, then press Back here. Turn the client off and on, and see that the phone finds it again.

### DEV-2: playing on another device

- Can be chosen from the menu of the person, from the menu of a title, and while something plays. Then everything someone plays goes to that device, until they choose this one again.
- What plays here moves there with its queue, at the same place and with the same tracks. The menu of the song or book that plays does the same. "Continue here" brings it back.
- While a device is chosen there is a button at the top of the first screen, which leads to its controls. On phones, tablets with a touchscreen and small windows it stands at the lower edge instead, and the controls have the form of a remote (PHN-28).
- The controls show what plays there, also when someone starts it on the device itself. They offer only what the device says it can do.
- A button shows its effect at once, before the device has confirmed it, and turns back if it did not happen.
- When the device goes away, the controls close, playing happens here again, and the client says so.
- Something sent to this client from elsewhere always plays here.
- The keys for playing (pause, stop, next, back and ahead, and those of a keyboard in DSK-8) are for what that device plays, on every page and on a TV too, as they are for music that plays here. The play key then starts nothing that is highlighted, except that it goes from one channel to another (LTV-5). With nothing on there, it sends what is highlighted.

**Check:** play a series on another device. Pause there and here, move along the time line, change the subtitles, and let the next episode start. Turn the other device off halfway.

### DEV-3: watching together

- People can start a group, join one and leave it, as far as the server lets them. A group and who is in it are always visible while it plays, and so is the reason when it waits.
- Pausing, seeking, the queue, repeat and shuffle go for everyone. The volume, the tracks and the quality are each person's own.
- Everyone sees the same moment, never more than a second apart. The time comes from the clock of the server, not from the device.
- In some videos a picture can only begin every few seconds. A device that ends up further on than the group waits there for the others, instead of jumping again.
- A device that falls behind skips to the others. It does not play faster where the sound suffers from that.
- When one device has to load, the others wait. Each device can choose not to be waited for.
- Where a device takes the sound away from someone (PLY-14), the others go on and do not wait for it. Once it gives the sound back, or someone there presses Play or chooses something, that device joins in where the others are by then, also when that is another title. Pause is for everyone there too.
- A channel plays from the moment each device tuned in, so a group only stops and goes on together there. Rewinding it is not offered. "Go to live" has everyone tune in again.
- Someone who joins a channel that has been on for a while holds nobody up, and neither does one that gets stuck. The server would wait for them for ever, because it takes every place in a channel but its beginning for wrong.
- Leaving the video does not end it for the others, and does not leave the group. There is a way back in.
- After a lost connection the client joins again by itself, unless that takes too long. It keeps trying as long as the server has not said no. The time in standby counts too.

**Check:** watch with three devices, one of them on a slow connection. Pause and seek from each, also two at the same moment. Leave the video on one and come back. Take the network away from one for ten seconds, and twice in a row for a moment. Take a call on a phone in the group: nobody else notices, and after it the phone is back with the others. Do it again with songs, and talk until the next one has begun. Once more, and stop the group during the call: what it plays later is heard on the phone too. Let one with an age limit into the group, and choose something they may not watch. Watch a channel, let another device join after a minute, pause for a minute, carry on, and go to live.

### DEV-4: what the server has to say

- The client says when the server stops, restarts and is back. After that everything goes on without signing in again.
- What changes on the server, such as a new film or a mark set on another device, shows up without going back to the first screen.
- When an administrator signs the device out, it says so and asks who is watching.

**Check:** restart the server while the client is on the first screen, and again during a film. Mark a film as watched on another device. Remove the device in the dashboard.

### DEV-5: the media controls of the device

- Many devices show what plays outside of the app that plays it, and have buttons for it: on the lock screen, in the panel of a desktop, on a keyboard or on headphones. There everything that plays here is shown too: its title, the series and number of an episode or the artist and album of a song, its picture, its length, where it is, how fast it plays and whether it is paused. Theme songs are not.
- Play, pause, stop, next, previous, a jump by some seconds or to a place, and the speed do there what the keys of the remote do here. In a group they are for everyone (DEV-3). How loud the app plays can be changed there too where a device asks for that, as Linux does. Phones with Android have the heart of a song and Shuffle there as well.
- What cannot be done is not offered. A channel and a recording that is running have no length. Songs, channels and groups have no other speed.
- It is right within a second of any change, whoever made it. While something just plays on, the device counts by itself and is told nothing.
- The picture is handed over as a file. Other programs learn neither the address of the server nor anything to sign in with, and what is written down about the controls in the log of the device names neither.
- Nothing stays there once playing ends, someone signs out, someone else takes over or the PIN is asked for. The same goes while the app is out of sight on a device that takes the player away then. Nothing can be started from there after that. Only a phone or tablet with Android still offers what was heard last (PHN-30), and there PHN-4 says when a PIN ends anything.
- Of someone who watches without a note (PPL-8), it only shows that something plays.
- Several copies of the app at once, such as the real one and one for development, are shown each by itself.
- A device without any of this, such as a Samsung TV, does nothing for it.
- What is said to a device that listens, such as Alexa's "pause", "play" and "rewind 30 seconds" on a Fire TV, does the same.

**Check:** play a film, an episode, a song and a channel, and look at the controls of the device each time: the title, the second line, the picture and the length are right, and the channel has none. Use every button there, move the mark, and choose another speed for the film. Pause, jump and go to the next song here, and see it change there. Leave a song alone for three minutes: the place there is still right. Open the page of a film with a theme song: nothing appears. Sign out while something plays, then do it again with a PIN by leaving the app out of sight for more than a minute: nothing is left there, and the play key of the keyboard starts nothing. Where playing goes on out of sight, play something, hide the window and remove the device in the dashboard of the server: within a minute it is silent and nothing is left there. Turn on "Don't note what I watch": the title goes. Look through what the device tells other programs, such as with `playerctl metadata` on Linux or `adb shell dumpsys media_session` on Android: the address of the server is not in it. On Linux, close the window in the middle of a film, and do it again by ending the process: `$XDG_RUNTIME_DIR/<ID of the app>` has no picture of it, the second time once the app was opened again. On a Fire TV, say "Alexa, pause", "play" and "rewind 30 seconds" during a film and during a channel: each is done within a second, and a pause stays one after she has spoken.

## Chromecasts and speakers

On phones, tablets and computers. A TV has none of it, and no setting for it.

### CST-1: one list

- "Play on another device" (DEV-2) also has the Chromecasts, TVs with Google Cast and speakers at home. This device comes first, then the apps that are signed in to the server, then those in the order they are found. Whatever comes later goes to the end, so nothing moves under a finger. On a phone the list is as high from the first moment on as it stays, and scrolls where there are more.
- Below its name stands what it is, "Chromecast" or "Speaker", and what is sent there from here. Of two with one name the model stands there as well. A TV on which a Jellyfin app is open is there once, as that app, because it can do more.
- They are looked for exactly while the list is open and somebody sees it. When none has been found after eight seconds, the list says that they have to be in the same network. Where the system does not let the app look, it says that, with the way to the settings.
- The one that was chosen says in its line how far it is, and the list closes once it is there. Whoever closes it earlier hears at the edge of the page how it went, also after others that did not answer, and what plays here plays on until then. Choosing it again on its way for another film sends that one, and nothing begins here meanwhile.
- A device that cannot show that it is a real one is asked about once each time it is chosen. It gets nothing before a yes.

**Check:** with a Chromecast and a speaker at home, open the list over a film: both appear within a few seconds. Choose the Chromecast: the film goes on there from the same second, and its remote is open here. Open the Jellyfin app on a TV with Google Cast: it is in the list once. Switch the Wi-Fi of the phone off, open the list, and wait for the sentence. Pull the plug of the Chromecast and choose it before it goes from the list. With six or more devices at home, hold a thumb over the first one while the others turn up: it stays there. While a film plays on one of them, send another to a speaker from its menu: the list says why not.

### CST-2: nothing of Google's, and a switch

- There is no code of Google Cast in the app, on any device. It talks to Chromecasts by itself, and tells Google nothing.
- "Chromecasts and speakers" is a setting of the device under Playback, on at first. When it is off, the app looks for none, connects to none and takes no lock for it, also not for coming back to one and not for signing out. Switching it off lets go of the one in use at once, and what plays there plays on.
- What a Chromecast tells Google by itself is not up to the app: it gets its player from there.

**Check:** `tool/check.sh` fails when one of Google's packages for it is among the parts of the app. Switch it off while a film plays on a Chromecast: the film goes on, the strip here is gone. Open the list, leave the app and come back, and sign out, all while the network is watched: nobody asks for `_googlecast._tcp`, and nothing goes to port 8009.

### CST-3: the same as on any other device

- What plays here goes there with its queue, its place and its tracks, "Continue here" brings it back the same way, and the next episode follows by itself. The remote (PHN-28) has only the buttons that work: no arrows, no typing, no repeat.
- A button shows what it does at once. Another track, or a place far away in the queue, begins the title there anew at the same second.
- On a speaker there is only what is heard. Channels and recordings that still run stay here, and the list says why.

**Check:** send the fourth of ten episodes in the middle, choose other subtitles and another sound, go to the next episode, and to one far down in the queue. Bring it back: the same second, the same tracks. Do it with an album on a speaker. Choose a Chromecast while a channel is on: the channel stays here.

### CST-4: it goes on without this device

- Whoever sent something there may leave the app, close it or switch the phone off. It plays on there, and the server learns the place. A phone with Android goes on showing it (PHN-36).
- Coming back finds it as it is by then, also after the app was closed: the strip is there within a second or two. Somebody who has chosen to play here again, or to leave the device, is not brought back.
- Nothing is started or ended there by coming back, also between two episodes and while a film is still on its way there. Then its title is there at once, with "Starting" or "Your server is still getting it ready", and can be stopped.
- A film that is stopped there costs the server nothing any more twenty seconds later, also when it was still on its way.
- What the same person plays on another Chromecast stays as it is, also when it is the same title.

**Check:** send a film, close the app for good, and wait for ten minutes. The film plays on, and the server has its place. Open the app: the film is at the lower edge at the right second. Tap "Disconnect", leave the app and come back: nothing of it is there. Send a film that the server needs more than ten seconds for, close the app at once and open it again: the film comes. Send it once more and stop it before it is there: twenty seconds later the server converts nothing. Send two episodes, close the app during the first, and open it for a second or two just when that ends: the next one comes.

### CST-5: when it does not work, it says so

- Within half a minute somebody knows what is wrong, in words: the device does not answer, it cannot reach the server at this address, it stopped by itself, somebody else has taken it. While the server is still converting, that is said instead, for as long as it takes.
- What did not work there can be gone on with here from the same place. When the device did not even begin, "Try again" sends the same there once more.

**Check:** choose a Chromecast that has no power any more. Use a server that only this computer can reach. Block the Chromecast in the dashboard of the server while a film plays. Start something else on it with another app.

### CST-6: a sign-in of its own

- Each cast has a sign-in of its own at the server, and never the one of the person. It ends when somebody signs out here, and with it what plays there. An administrator can take it away alone.

**Check:** in the dashboard of the server there is one more device while something plays there. Sign out on the phone: the film stops, its place is kept, and the device is gone from the dashboard.

## On Android TV

### ATV-1: starting and leaving

- The app is in the start menu of the TV with its name and a picture of its own. Fire TV and Google TV show only the icon, so there the name stands in it. A device without such a menu, such as a tablet, has it among its other apps.
- A box at a TV has the same pages as a TV, also when it says that it has a touchscreen, as long as none is there.
- Until the first page is there, the screen has the colour of the app. It is never white.
- Back on the first screen leaves without asking, also on "Who's watching?". Everywhere else it goes back, or closes what is open.
- Whoever comes back finds the app as they left it, at once. That goes for Back, the Home key, and a screen that was off. Starting it while it runs shows the one that runs.
- A film that was on when they left waits for them, paused, with its picture. Leaving stops it at once: within two seconds the sound and the decoders of the device are free for others, and the server knows the place. After that nothing of the app runs until they come back.
- When Android has ended the app in the meantime, it starts from the beginning, with everybody still signed in. What the same person had on is there again, paused at the same place, with the same tracks and what was lined up. So is every version of a film (TTL-1), and every file of one in several files. A channel is not, nor what a group watched (DEV-3), nor anything that was not to be noted (PPL-8). Nothing is there after somebody closed the app in the list of apps, or once someone else has used it.
- Nothing about the device or the screen starts it anew: another resolution or size of text, turning it, a keyboard that is plugged in, another language.

**Check:** start the app from the menu of the TV. Go back on the first screen, and start it again. Open a film, press Home, and start it again: the film is there. Do the same with the screen switched off and on. Press Home on a page, end it with `adb shell am kill org.everyfin`, and start it: it opens on the home page. Do the same during a film, during the second file of one in several files, during an album, during a channel, and once more as someone else. On a page of a library, change the resolution of the TV, or `adb shell wm size` and `adb shell wm density`: the highlight stays where it is.

### ATV-2: the remote

- Everything can be done with the arrows, OK and Back. Where a remote has more keys they work too: play, pause, stop, forward, rewind or their skips, the next and the previous title, the next and the previous channel, and digits (LTV-1).
- The menu key does what holding OK does. Keyboards have one as well.
- With a key held down, the highlight goes as fast as on a Samsung TV. Android repeats a key twice as often.

**Check:** sign in on a new device with the arrows, OK and Back alone. Hold Right in a long row: it goes on after half a second, by ten titles in a second. Hold OK on a title, and press the menu key on another one.

### ATV-3: what belongs to the device

- Sign-ins and settings are never copied: not to the cloud, and not when somebody moves to a new device. No other app can read them.
- The app may use the network, see what kind it is, and install its own new versions (VER-2). It asks for nothing else. On a Fire TV it may also hear from Alexa (DEV-5), which nobody is asked about.
- What people watch stays between them and their server. So the row "Continue watching" of the TV's own start menu does not have it: the present way to be in there ends in 2027, and the next one tells Google what somebody watches.
- Pictures (ENV-5) go when Android needs the room, and come again.

**Check:** `adb shell bmgr backupnow org.everyfin` says that a backup is not allowed. In the settings of the TV the app has no permissions.

### ATV-4: the screen

- While a video, music or a slideshow runs, the screen stays on and the screensaver of the TV stays away, because it would end them. When they are paused, the TV does as it is set.
- While music plays, what is on becomes small on black and moves after five minutes on every page (MUS-5), also for someone who has turned the screensaver of the app off.

**Check:** `adb shell settings put system screen_off_timeout 60000`. Play a film for two minutes, and then an album with the screensaver of the app turned off, on the home page: both go on. So does a slideshow of photos. Pause: the screensaver of the TV comes after a minute.

### ATV-5: playing

- Films, channels, recordings and music play as on a Samsung TV: from where someone stopped, with jumps, other sound, other speeds, and back to live.
- A film never plays without its picture or without its sound because the device cannot decode it. Then the server converts it.
- When the device still holds on to the last film, what plays next waits for it, and is tried twice more within about 15 seconds. Only then the server helps.
- When the decoder of the device fails in any other way before the first picture of a film that was opened right after another video, it is tried once more, with everything let go of before. Only then something else takes over. When it refused the film, that takes 1 to 4 seconds longer. When it showed nothing, it takes up to 10 seconds longer, at most 17 in all, unless the decoder already needs seconds to open. A channel is not tried again, and neither is what the device does not claim to play.
- The playback information says "picture on try 2" when it took more than one, and the log says why.
- When the chip does not do it, a decoder without a chip takes over only for a video that Android says it keeps up with, never for a film in 4K on a TV. Otherwise the server helps at once. When that was right after another film, this one is tried as it is again the next time.
- When the decoder of the device gives up on a film, it goes on at the same place. When that happens a second time, the server converts the rest of it, if it can, and the app says so. Only for this time, and never for a channel.
- What plays next begins without the menus of the app ever standing still, also when the server does not answer.

**Check:** `tool/test_android_player.sh <device>` passes. Play a film from the start and from the middle, and jump in both directions. Go from one channel to the next ten times, wind one back and return to live. Play a running recording from its beginning. Go from one 4K episode to the next with "Next" five times: each plays as it is. That matters most on a TV with a chip from Realtek, and none has shown it yet. Open a film in 4K and HDR10 five seconds after leaving it: it plays, as it is or from the server, and the playback information never names a decoder without a chip. In an emulator with Android 11 and `adb root`, end `media.codec` while a film opens right after another one: it plays with the same decoder, on try 2. Do that to the first film after a start: another decoder or the server takes over at once. On a Fire TV with a chip from MediaTek, play `trailing-pps.mp4` of [androidx/media#3648](https://github.com/androidx/media/issues/3648) to its end.

### ATV-6: what the device can play

- The app asks the device what it can play, and so do its settings ("What this TV can play"). There is no list of devices, apart from those with a fault that no app can notice: so far one stick, which is silent when it passes DTS-HD on.
- Sound goes to a soundbar or receiver as it is, for everything that this one takes. When it is switched on or off, that counts for the next film, and the one that plays goes on.
- A receiver that is away for a moment, as when the screen changes its rate, changes nothing: the film begins with its own sound once it is back.
- What the device decodes too slowly, and every kind of HDR that its screen does not show, is converted by the server.
- A broadcast in halves (1080i, 576i) is shown in whole pictures, without combs at edges that move.
- When a decoder shows no picture, another one or the server takes over within ten seconds, or 17 right after another video (ATV-5). It does not happen again with the next film.

**Check:** compare "What this TV can play" with what its maker says. Play the test cards of HDR10, HDR10+, HLG and Dolby Vision 5, 7, 8.1, 8.4 and 10.1. Watch a channel in 1080i with something in it that moves sideways. With a receiver, play a film with Dolby and one with DTS, and see on the receiver what arrives. Switch it off in the middle, and on again.

### ATV-7: evenly moving pictures

- The screen goes along with a film: 24 pictures a second are shown as 24, and not as 60 of which some stay longer. The app never changes the size of the picture for it.
- "Match the screen to the film" in the playback settings switches that off, for everyone on this device, from the next video on. It is on at first, and a line beside it says what it does. Only devices whose screen can change its rate have it.
- From Android 12 on the TV has a setting for this too, and nothing changes where that one says no.
- The film begins once the screen is there again, never while it is black. Between two episodes it does not change, also while the next one is announced, nor between two channels. It goes back about two seconds after the last one.
- The video behind a page and a trailer in there change nothing.

**Check:** on a TV that says what it receives, play a film with 24 pictures a second and a broadcast with 25: the TV shows 24 (or 23.976) and 50. See the very beginning of both. Let one episode run into the next: the TV stays at 24. Leave the film: after two seconds the TV is back at 60. Switch "Match the screen to the film" off: the same film leaves the TV at 60 and begins without a black moment. From Android 12 on, switch it on again and turn it off in the settings of the TV: nothing changes either. On a device with one rate, such as the emulator, the setting is not there.

### ATV-8: the size of things

- Everything is as large as on a Samsung TV, whatever the device has set for its resolution, the size of its display and that of its text. Whoever wants it larger or smaller has the zoom levels (ENV-6).
- Where a TV cuts off the edges of its picture, up to a fortieth of it on each side, everything can still be read, apart from the letters beside a long library. How much a TV cuts off no app can find out, so more than that is set at the TV or at the box.

**Check:** with a page open, `adb shell wm size 1280x720`, `adb shell wm density 480` and `adb shell settings put system font_scale 1.3`, each undone after a look: the page is the same, only less sharp with the first. On a real TV, hold Down in a long library: all letters at the right are there.

## On LG TVs

### LGT-1: starting and leaving

- The app is among the apps of the TV with its name and its icon. It is for TVs with webOS 26 or later.
- From the press on that icon until the first page, the icon stands on the black background of the app (ENV-9). Nothing flashes in between.
- Back goes back or closes what is open. On the first page the app asks whether to close it. The TV never asks that by itself.
- Started again while it runs, the app is as it was left.
- Who is signed in, and everything that was set, is still there after the TV was off, after its plug was pulled, and after a newer version was put over the older one.

**Check:** open a film's page, and press Back until the app asks. Choose to stay, press Home, and start it again: the same page is there. Press Back and close it: the TV shows its own home page, and the next start begins anew. Put a newer version over it: whoever was signed in still is.

### LGT-2: the remote

- Everything can be done with the arrows, OK and Back, and also by pointing, pressing OK there and with the wheel. No remote of LG needs any other button.
- The highlight goes along with the pointer, and nothing scrolls or opens because of it. OK does there what it does with the arrows: it opens the page of a title, wherever on its card the pointer is, and held down it opens its menu.
- An arrow hides the pointer and goes on from what it was on. Moving the remote brings it back.
- The wheel moves the page, the channels of the guide, and the pages of a book. A row that goes on has an arrow at its end while the pointer is on it, and the guide has arrows for earlier and later while somebody points. With the arrows alone every page looks as on other TVs.
- Over a film the pointer brings the controls, and goes with them. OK on the picture pauses and goes on, and on the line it goes there.
- Play, pause, stop, forward, rewind, the channel buttons and the digits do what they do on other TVs, where the remote has them. The coloured buttons do nothing, as on other TVs.

**Check:** sign in with the arrows, OK and Back alone, and once more by pointing. Turn the wheel over a long page. Point at a film in the second row, and hold OK: its menu opens. Play it, wait until the controls are gone, and move the remote: they are back, with the pointer.

### LGT-3: away and off

- With another app in front, or while the TV is off, nothing plays, nothing goes on, and the client has no line to the server. That counts as well while a TV only looks as if it was off, so that it is there at once the next time.
- Whoever comes back is where they were, and what they see is loaded again by itself.
- When the network goes away and comes back, each page goes on by itself within half a minute. Nobody has to press "Try again".

**Check:** open a library, switch the TV off for a minute and on again: the library is there. In the dashboard of the server the TV was gone meanwhile. Do it during a film: it stands where it was, or a little before. Do it with another app in front: the server hears nothing of this one until somebody goes back to it. Pull the network cable, open another library, and put the cable back: the titles come.

### LGT-4: what belongs to the TV

- The language, the clock and the time are those of the TV. In the lists of the server it is called "LG TV" and its model.
- A running video keeps the screensaver of the TV away. Paused, it comes as set there.
- What the TV can play is found out from the TV and from what LG says for its size of screen, never by its model: 4K, 8K, HDR, Dolby Vision and DTS only where it has them. A TV that answers nothing gets what every one of them plays, and nothing fails because of that.
- A TV with little memory keeps fewer pictures, and loads them again more often.

**Check:** set the TV to another language and time zone, and start the app: both are right. Play a film in Dolby Vision, on a TV that has it and on one that only has HDR10: each shows its own sign for it. Pause a film, and wait for the screensaver. Scroll through a library of thousands for minutes: the app stays open.

### LGT-5: what plays

- Films, channels, recordings and music play as on the other TVs: from where someone stopped, with jumps, other sound, subtitles and another speed. A recording that is still being made plays from its beginning, and can be jumped through up to now.
- The picture is shown whole, in its own shape. The app never freezes, whatever the TV or the server does with a video: going back works at once.
- When the app is closed or left in the middle of a film, neither picture nor sound stays behind.

**Check:** `tool/test_webos_player.sh` makes an app that passes on a TV. Play a film from its middle, jump ten times, change the sound, and pick 1.5 as the speed. Change the channel five times in a row, and as fast as the remote goes. Play a running recording from the beginning and jump up to now. Open and close a film twenty times, with someone at the TV who can pull its plug. Close the app in the middle of a film, and press Home in the middle of another one: the TV shows its own pages, without sound.

## On a computer

### DSK-1: the window

- The first time, it is as wide as two thirds of the largest screen, but at least 1280 points where the screen has them, in the shape of a film. After that it is as large as someone left it, and fills the screen if it did then. In full screen it starts again if it was closed like that, but not when only a video had begun it (DSK-7). It is also in the same place, on desktops that tell an app where its window is. That goes for the window that full screen goes back to, too. Some have the app start put away, such as with the computer: then it is like that once someone gets it back.
- It never opens larger than the screen, nor where there is no screen any more. It can be made as small as 640 by 360 points.
- It appears with its first picture in it, never empty.
- The app runs once. Starting it again brings the window that is there to the front, as far as the desktop lets it.
- Closing the window ends the app, except on a Mac (DSK-12). So does Ctrl+Q, from anywhere. It asks nothing. The window is gone at once and stays away, also out of full screen. The server hears where someone stopped, just as when leaving on a TV. A book or comic that is open is ended first, as if someone had gone back out of it (BKS-1). What was changed a moment before is kept. For that the app may stay a moment longer, but never more than 5 seconds. Starting it again in that moment opens it again.
- Going back never closes the app. Where there is nothing left to go back to, Escape and the button of the mouse for it do nothing, and nothing is asked. A computer has a window to close: with its own button, the key of the desktop for that, such as Alt+F4, and Ctrl+Q (Cmd+Q on a Mac).

**Check:** open the app for the first time. Make the window larger, move it, close it and open it: it is as it was. Do the same with one that fills the screen, and then make that small again. Do it with full screen on the second screen, once with both screens and once with that one gone, and press F11 after it: the window is as large as before, and in sight. Close a film that was put in full screen, and open the app: it is a window. Start the app from the menu while it runs behind another window. Play a film, close the window, and look at the place on another device. Do it again with the server switched off and the film in full screen: the window stays away, and in the list of processes the app is gone within 5 seconds. Read a short book up to its last page and close the window there: on another device it is marked as read. Close the window ten times right after it opened: the system reports no crash. On the first screen, and on "Who's watching?", press Escape and the button of the mouse for going back a few times: the app stays, and asks nothing. Press Ctrl+Q there, in the search, and over a film: the window is gone at once each time. On Windows, close the app in full screen, and start it from a shortcut that opens it minimised. Close it from the taskbar, and start it like that once more: brought up, it fills the screen. Do the same with a window that was maximised.

### DSK-2: other people on the computer

- What the app keeps can only be read by the person whose account on the computer it is: settings, sign-ins and pictures. That goes for files that were there before, too.
- When the settings cannot be read, the app starts with new ones. The old ones stay beside them (`settings.json.unreadable`), and a report says so.
- Two people with accounts of their own on a computer have an app of their own.

**Check:** on Linux, `ls -la ~/.local/share/org.everyfin ~/.cache/org.everyfin`: the folders say `drwx------`, and `settings.json` says `-rw-------`. Allow everyone to read them, start the app, and look again. On a Mac they are in `~/Library/Application Support` and `~/Library/Caches`. On Windows, `icacls %LOCALAPPDATA%\org.everyfin` names nobody but this person and `SYSTEM`, and `settings.json` in there is not text that anyone could read. Add `/grant *S-1-1-0:(OI)(CI)R /T` to let everyone in, start the app, and look again with `/T`, which goes through all that is in there. Close the app, write anything into `settings.json`, and start it: it asks for a server, and the old file is still there under its new name.

### DSK-3: what the computer does meanwhile

- The screen stays on and is not locked while a video plays. When it is paused or over, and with music, the computer does as it is set. When the window is closed, nothing of this stays.
- What plays goes on while the window is behind others or put away. A film can also start there, from a phone or in a group, and has its picture once the window is back.
- When the computer is about to sleep, the server first hears where someone stopped. After waking up, the video waits there with its picture, as soon as the server can be reached, and does not start by itself. So far that holds on Windows and a Mac.
- Pages outside of the app, such as trailers (TTL-8), open in the browser. Only addresses of the web are opened.

**Check:** set the screen to go dark after a minute, and play a film for three. Pause it and wait. Put the window away while a song plays. Start the app, put its window away and have a phone play a film on it: there is sound, and the picture as soon as the window comes back. Open the page of a trailer that is on the web. On Windows, `powercfg /requests` as an administrator names the app while a film plays, and not when it is paused. On a Mac, `pmset -g assertions` does. Send the computer to sleep in the middle of a film, and look at the place on another device. Wake it up: the film is in sight, paused.

### DSK-4: the mouse

- Everything that can be pressed can be clicked, and the pointer is a hand over it. The highlight goes along with the mouse, and nothing scrolls or opens because of it. The other button of the mouse does what holding OK does.
- After the wheel, an arrow goes on from what is on the screen, and not from where the highlight was before. A long text goes on from there as well.
- The wheel moves the page also from its margin, or from what is said above the rows. Over the bar at the top it moves the bar.
- A row that is longer than the screen has an arrow at each end where it goes on, while the mouse is over it. Names at the top and buttons that do not all fit have it all the time. A list has a bar at its side at a desk, while it moves and while the mouse is there.
- A key hides the pointer, and moving the mouse brings it back. A page that opens under a mouse at rest starts where it always does, and one that is left with it shows what was opened there, also right after the wheel.
- A double click on a title opens one page.
- A picture with a play sign (PHN-10) plays at once when it is clicked, and the name beside or below it opens the page. OK and Enter open the page, as on a TV.
- Moving the mouse over a page builds the two things that it goes between, and never a row or the page.
- The lines of music and audiobooks, of a book, and of another device that is being controlled take the mouse as the one over a video does (DSK-10): pointing says what is there, a click goes there, a drag goes there once it ends, and Escape in between leaves everything as it was.
- In a book and among photos, a click at a side turns there, the wheel turns too, and a click in the middle shows the buttons. The pointer goes when it rests.
- A TV that has a pointer or a mouse takes clicks and the wheel, and the rest stays as it is with a remote. One whose own remote points does more (LGT-2).

**Check:** go over the home page, a library, a list of songs, the settings and the menu of a title with the mouse, and look at the highlight. Click with the other button on a title. Turn the wheel a few screens down in each, and press Down. Go to the end of a row with its arrow, and to the end of a library with the bar at its side. Leave the mouse in the middle of the screen, and open a library with the keys. Read a few pages of a book with the mouse alone, and drag along its line to another chapter. Do the same with a song, an audiobook and a film on another device. Turn the wheel over the page about a title, and over the words of a song, and press Down.

### DSK-5: typing

- Wherever something is typed there is a text field, and no keyboard on the screen. It has a cursor, marking with Shift or the mouse, copy, paste and undo with the usual keys, and a menu for those under the other button of the mouse. Letters of every language come in the way the computer types them, and while someone chooses words all keys belong to that.
- Enter goes on, and never types anything. Esc goes back. Up, down, and left or right from the end of the text lead to what is around the field. Tab goes to the next one (DSK-15).
- Passwords are hidden. The eye at the end of the field shows one, and hides it again. Input methods for other scripts stay out of passwords, PINs and codes: they would show them in a window of their own, and make other letters of them.
- A new password is chosen on one page, with the old one above it and the new one once more below. What is wrong stands beside the line it is about, with the cursor in that line, and the rest stays. The page only goes once the password is changed. An empty new one is never taken, because Enter alone would lead there: "Remove password" is for that.
- Whoever is not in the list types name and password on one page. Until the password is right, the question comes back at once with the reason, and the name is still there.
- The search has its field above what was found. Down leads there, and so does Enter, which does not wait for more letters: it goes there with the first answer to what is typed, and never to what was found before. Up leads back to the field, and what is typed next takes the place of the old words.
- PINs, codes and channel numbers are typed on the keyboard too, without a field. The place for the next digit is marked, and a code can be pasted. For those with only the mouse in their hand, a page that asks for a PIN or a code has ten digits to click and one to take the last away. A digit is only lit while the pointer is on its way to it: not once it was clicked, also not on the page that comes next, and not for what is typed.
- Letters that do something elsewhere do nothing but type here. The mouse on its way over a button does not end the typing, and a click does.
- A phone that is used as the remote fills in the field that someone is in.

**Check:** sign in with "Someone else", once with the keyboard alone and once with only the mouse for everything but the letters. Type a wrong password first, and look at it with the eye. Change the password: once with two new ones that differ, once with the wrong old one, and once with the server switched off. Then change it back. Mark a word with a double click, and copy and paste it with the mouse. With an input method such as Fcitx, type a Japanese title into the name of a playlist: the arrows and Enter choose the words, and the next Enter goes on. Leave it switched on, and type a password and a PIN. Hold Enter when opening a page with a field. Give a person a PIN, and get in with it, once with the keyboard and once with only the mouse. When the PIN is asked for once more, no digit is lit until the mouse goes to another. Search for a film and press Enter right after the last letter, also with a slow way to the server: the highlight goes to it once it is there. Open it with Enter, go back, and do the same with another without touching the mouse.

### DSK-6: going back

- Escape, Alt with the left arrow (Cmd with [ on a Mac), the button for it on a mouse or a keyboard, and an arrow at the top left of every page but the first all do what Back does. One press goes back once, however long it lasts.
- A click beside a menu or a question closes it, and does nothing else.
- With the pointer on the screen, Back leaves the page at once. With the keys, it first leaves what only they went to, such as the buttons of a book. On the first page it leads the keys to the bar and to the start, and then does nothing (DSK-1).
- On what fills the screen, the arrow comes and goes with the pointer.
- A TV answers its own key for Back, as in every other app. The client does nothing of its own with it.

**Check:** open a film, one like it, and its menu. Go back with each of these, once in between with the key held down. Click beside the menu, and on its title. Press Escape three times on the first page: the app is still there. Double-click "More" on the page of a film: its menu stays open.

### DSK-7: full screen

- F, F11 or Alt+Enter has the app fill the screen its window is on, and brings the window back. So do the button over a video and a double click on its picture. Escape brings the window back first, and only then goes back. So no text on the screen promises what else it does, such as over a photo that is close.
- What began during a video ends with it, and goes on from one episode to the next. What began before stays.
- It follows when the desktop does the same by itself. The window comes back as large as it was and where it was, also to a half of the screen. If it was put away or behind others when the video ended, it stays there.

**Check:** with two screens, move the window to the second one and press F. Play an episode, press F, and let it go on to the next one. Go back: the window is as it was. Do that with a window on a half of the screen, too. Put a film in full screen away with the desktop's own key, and end it from another device: nothing comes up, and the window is as before once it is asked for. With screens of different scale, take a film in full screen from one to the other, and leave full screen there. Press F on the first page, play something and go back: it still fills the screen. Press Escape twice in a film in full screen. Fill the screen with the keys of the desktop, and leave with F.

### DSK-8: keys for playing

- Space and K pause and go on, and J and L jump back and ahead, over a video and wherever music plays. M turns the sound off and on, and says so. F is full screen (DSK-7). Ctrl+F (Cmd+F on a Mac) opens the search from everywhere but a video.
- At a desk, up and down make a video louder and quieter, also a channel. + and - do the same wherever something plays. A sign says how loud it is, and holding the key goes on.
- Up and down are for the buttons over a video as soon as those have the highlight. At a desk it only goes there with Tab, or with Enter, which also pauses a film. Tab goes on from the timeline along the buttons and to an offer such as "Skip intro", and Shift+Tab goes back. The mouse, Space and jumping bring the controls without it. Where the mouse went over a button or clicked it, the arrows are still for the video, while Enter and Tab go on from that button for as long as the mouse is there.
- They work on every keyboard, also on one at a TV, but there how loud it is belongs to the TV. Digits stay channel numbers, and so does a dash after one of them.
- They never start or open what is highlighted, and do nothing while someone types.
- While something plays on another device that was chosen, they are for that device on every page (DEV-2), and on its own page so are those for how loud it is. Among photos they are for the slideshow.

**Check:** play a film and press each. Open the menu for subtitles, and press Space. Put on some music, go to a page with films, and press Space on a film: the music pauses. Press L, then M twice, and hold -. In a film press down five times, once after moving the mouse, once after a click on the picture, and once after turning the sound off and on with the mouse. Press Tab twice and down, and go to the subtitles with the arrows alone. Press Ctrl+F there, and type a word that has all of these letters. Type the number of a channel over another one.

### DSK-9: what only a TV needs

- In a window there is no screensaver, and nothing gets small and moves to keep the screen from burning in. The desktop has a screensaver of its own, and the window is only a part of the screen. In full screen both are as on a TV (ENV-1, MUS-5), and the settings say so. A key, a click, the wheel or moving the mouse ends it. A mouse that is only nudged does not. Leaving full screen ends it too.
- The brightness of the screensaver is not among the settings, because the screen itself has one within reach.
- Nothing gets darker over a video in HDR, and there is no setting for it. White in a window is as bright as in every other window.
- The rest stays, because it is as useful at a desk: the clock of the app, which is the only one in full screen; the question whether someone is still watching; "Who's watching?" and PINs; theme songs; the number keys for channels.

**Check:** choose one minute, play music and leave its page open in a window for three minutes: it stays as it is. Fill the screen, and wait for the screensaver. Tap the desk, then move the mouse. Choose "Show it now" with a click: it stays until the mouse is moved.

### DSK-10: the mouse over a video

- Moving the mouse brings the controls, and they go together with the pointer once it rests. While the video is paused, or a menu is open, both stay.
- A click on the picture pauses or goes on, but not the click that brings the window to the front. A double click is full screen (DSK-7), and pauses nothing.
- At a desk the sign before the timeline is a button, which shows what it does: pause while it plays. On a TV it shows what the video is doing.
- The wheel makes it louder and quieter, and a sign says for a moment how loud it is. At a desk there are also a button and a line for that among the controls, and with the music that plays. How loud it is stays for the next time, on this computer.
- Pointing at the timeline says what is there: the time, the name of the chapter or the part, and the picture that the TV shows while jumping. Nothing else happens. A click goes there. Dragging shows the way, and the video jumps once, when the mouse lets go. Escape in between leaves everything as it was.
- A press near the beginning of a chapter goes to its beginning. The same goes for both ends of the parts that can be skipped, which are lighter on the line at a desk.
- On a channel and in a running recording only what there is can be reached. At a desk "Live" stands at the end of the line: lit while that is on the screen, and otherwise the way there. While someone drags along it, the line stays that of the programme they began in, also past its end.
- Where nobody knows how long a video is, its line takes no clicks, because no place on it means a time.
- With the pointer on the screen, Back leaves the video at once.
- The people in "About this title" can be clicked. The box for the timing of subtitles has arrows at a desk, for small steps and for large ones, and a click beside it closes it.
- "Are you still watching?" is not asked of someone who moved the mouse.

**Check:** play a film and leave the mouse alone: controls and pointer are gone after four seconds. Move it, and click the picture twice slowly, then twice quickly. Pause and wait. Put another window in front of a part of the film, and click on the film: it comes to the front and plays on. Turn the wheel, look at the line, and drag it to the other end. Turn the sound off there. Shift the subtitles with the mouse alone. Start the app again and play something: it is as loud as it was. In an episode with chapters and an intro, go along the timeline, click just beside where the intro ends, and drag through the whole episode: the picture stands still until the mouse lets go. Press Escape while dragging, in full screen: it stays full, and the video plays on where it was. Click twice in a row while the first jump is still loading. On a channel, click some minutes back, and then on "Live". Go back to the programme before with the arrows, drag its line to the end and a little back again: the times above it follow the mouse.

### DSK-11: films, channels and music on a computer

- Everything plays that plays on a TV, and more: the original file goes out untouched for nearly all kinds of video and sound. The graphics chip decodes where it can, and otherwise the processor does. The playback information says which. On Linux a film in 1920 × 1080 also runs smoothly where no driver knows the graphics chip, on four processors of a current PC.
- Nothing else has to be installed, no player and no codecs. The licences of what comes with the app are in About, each with where its source is and what was changed in it.
- On a Mac and on Windows, a video in HDR is brighter than the white of the app where the screen can do that: HDR10, HLG, and Dolby Vision that has one of them inside. When the window goes to another screen, the picture follows what that one can do. About names the kinds that the screen shows which the window is on. On Windows someone has to have switched on HDR for that screen, in the settings of Windows. The app never does that by itself.
- Elsewhere HDR is shown in normal brightness, in the right colours. The playback information says so for a video in HDR, and only then. About says it in the same words.
- Nothing pauses by itself, whatever other programs do.
- Whoever can sign in to a server can play from it, also over https with a certificate that someone made at home and added to the computer. On Windows, the server has to speak TLS 1.2 for that, and not only 1.3. The app has to be started again there after the certificate was added.
- What breaks off shortly before its end is not taken for watched, and the next one does not start. It goes on from there as soon as the server answers.
- A computer without speakers or headphones plays everything all the same, and the server has nothing to convert because of that. The app says so once when something starts to play, then in the playback information, and to whoever makes it louder. As soon as there is something to hear it with, the sound comes by itself, also in the middle of a film.

**Check:** on a computer without mpv or VLC, play a film with DTS, one in 4K and HDR, a channel and a song. Compare the colours of the film in HDR with a TV. On a Mac with a screen for HDR, open a page with white on it beside the film: the lights in the film are brighter. Move the window to an ordinary screen and back while it plays. Do the same on Windows, and switch HDR off and on in its settings meanwhile. Open the playback information, and see what decodes. On a computer without an output for sound, play a film with several sound tracks and a song: the film is the original file, and a message says why it is silent. Play another one: no message. Plug in headphones meanwhile: there is sound within three seconds. On Linux, do the same by stopping and starting the sound service (`systemctl --user stop pipewire-pulse.socket pipewire-pulse.service`), with a film and with a channel. Resize the window, fill the screen, put the window away and bring it back while a film plays: the sound never stops. Play a film over https with a certificate of your own (`tls internal` in Caddy) that this computer was told to trust. Pull out the network cable in the middle, and put it back. Do the same half a minute before the end of an episode and of a song, before the rest has come in.

### DSK-12: the habits of a Mac

- The app needs a Mac with Apple silicon and macOS 12. It is one file that goes into the folder with the programs, and nothing else is installed.
- Closing the window, with its button or Cmd+W, leaves the app in the Dock. A film stops then, and the server hears where. Music goes on. A click in the Dock, or opening the app again, brings the window back with the page that was there. It fills the screen again if it did, unless a film had begun that. While the window is closed, and without music, the app has no line to the server, so nobody finds it as a device to play on. That stays so when the Mac sleeps and wakes up. For the PIN of a person that counts as leaving the app. Behind other windows, in the Dock and on another desktop everything goes on, as on every computer (DSK-3).
- Cmd+Q ends the app, from anywhere and without a question. The window is gone at once, and the rest is as in DSK-1. It never holds up logging out or shutting down.
- The menus at the top of the screen have what people expect there, with the usual keys: about the app, the settings (Cmd+,), hiding and ending; closing the window; undo, redo, cut, copy, paste and select all; the search (Cmd+F); the zoom levels (Cmd with 0, plus and minus) and full screen (Ctrl+Cmd+F); the Dock (Cmd+M), and what macOS itself adds. They are in the language of the app. Cmd with 0 is called "Automatic Size" there, because it chooses what the settings call "Automatic" (ENV-6), and not the size of 100 %.
- What would do nothing right now is grey: the settings and the search over a video and while nobody is signed in, copying where nothing is marked, the zoom levels without a window. The settings and the search bring the window back first.
- The green button fills the screen in a space of its own, and so do F and the menu (DSK-7).
- While nothing moves, nothing is drawn, so the battery does not notice an app that is open.
- The server lists the Mac by the name that its owner gave it.
- The first time, macOS asks whether the app may look for devices at home. The question says what for: to find Jellyfin servers and to play from them, also on TVs and speakers. Whoever takes a while to allow it still sees the servers a few seconds later (PPL-3). Nothing else is ever asked for.

**Check:** open the app and close the window with Cmd+W. Click it in the Dock: the same page is there. Do the same while a film plays, and look at its place on another device. Do it once more with the window about the app open beside it. Play a film, press F, and close the window with Cmd+W: from the Dock it comes back as large as before the film, also after ending the app and opening it. Close the window while a song plays, and then end the app with Cmd+Q. Give a person a PIN, close the window for more than a minute and bring it back. Go through all menus on the first page, in the search with a marked word, over a film, and with the window closed, and see what is grey. Press Cmd+, on the page of a film. Press the green button, then F. Leave the first page open for a minute, and look at the processor time in the Activity Monitor: it stands still. Log out of the Mac while a film plays: nothing holds it up.

### DSK-13: the habits of Windows

- The app needs Windows 11, or Windows 10 from version 1809 on, and a 64-bit processor from Intel or AMD. Nothing else has to be installed, no Visual C++ and no .NET.
- The installer takes one press, is for one person and asks for no administrator. The app is in the start menu then, and nowhere else. A folder out of a zip does the same wherever it is put, with the same settings.
- A new version goes over the old one, also while that runs: it closes as with its button, and everybody stays signed in. Files that the new version no longer has are gone.
- Removing it asks first, then closes it as well, and asks whether the settings and sign-ins should go. "No" is what Enter does. Apart from those, nothing of it is left.
- Alt+F4 closes the window, and Alt with the space bar opens its menu. Alt alone does nothing, and no key makes Windows beep. The window goes to a half of the screen, to its top and back as every other one does.
- A media key counts once, with the app in front and behind another window.
- The title bar is dark, whatever colours the rest of Windows has.
- Every screen can show things in a size of its own. The window follows when it goes to another one, and texts stay sharp.
- Signing out and shutting down end the app as its button does, and it never holds them up for more than 5 seconds.
- When the driver of the graphics chip is updated or crashes, the window is black for a moment. Then the app opens anew by itself: in the same place and size, put away if it was, and behind another window if it was. A film that was on is there, paused where it was. From a page or a channel it opens at the first page. If that happens again and again, it opens without the film after the third time, so that a film can never keep the computer from being used.
- While nothing moves, nothing is drawn, and the processor has nothing to do.
- The first page does not wait for the part that plays films. Nor does a film that is started right away begin any later because of that.
- To everything else a film and what the app shows above it are one window: a picture of the window, a recording and a stream of it have both.
- Sound goes where Windows sends it, together with that of other programs. When someone chooses another output, or pulls out the headphones, it is heard from the next one at once. Surround sound is decoded here and not passed on to a receiver.

**Check:** install it on a PC that has never seen it, as someone without the rights of an administrator. Sign in, play a film, and install a newer version meanwhile: the film's place is on the server, and the sign-in is still there. Press Uninstall while the app runs, and answer No: it goes on as if nothing had been. Remove the app and keep the settings, install it again, and then remove it with them: `%LOCALAPPDATA%` and `%LOCALAPPDATA%\Programs` have nothing of it. Press Alt+F4, Alt+Enter, Alt alone, and the Windows key with each arrow. Press Play/Pause on the keyboard ten times during a film, first with the app in front and then with another window there: each press pauses it or has it go on. Press Previous in the middle of it: it goes to its start. Move the window between a screen at 100 % and one at 150 %. Sign out of Windows while a film plays, and look at its place on another device. Leave the first page open for a minute, and look at the processor time in the Task Manager: it stands still. Play a film, open a menu over it, and take a picture of the window with Alt and the Print Screen key. Choose another output for the sound in the middle. Press Alt+F4 in the middle of a film, twenty times: Windows never reports a crash. As an administrator, start the graphics driver anew (`pnputil /restart-device` with the ID of the graphics chip) in the middle of a film, on a page, in full screen, and with another window in front: a moment later everything is as it was, and the film waits.

### DSK-14: the mouse in the guide

- Pointing at a programme or a channel moves the highlight there, and says above the guide what it is. Nothing else moves. A click does what OK does, and the other button what holding OK does.
- The wheel goes through the channels, one for each notch. With Shift, or turned sideways, it goes through time in half hours. It does so from everywhere on the page, and what comes under the mouse is highlighted.
- Dragging moves the guide both ways, together with the mouse. Let go on the way, it goes on a little. It comes to rest at a whole channel and a half hour. Two fingers on a touchpad do the same, in the direction that they began with.
- An arrow at each end of the times goes on by what is on the screen, less half an hour. They stay where they are, and are faint where the guide ends. A click on a time puts that at the beginning.
- The arrows of the keyboard go on from the highlight that is on the screen then.
- On a TV a click on a programme, a channel or a time does the same, and the rest is left to the remote.

**Check:** go over the guide with the mouse, and read what it says. Click on something that is on, on something later, and on a channel. Click with the other button. Turn the wheel, also with Shift and from above the guide, and press Down after it. Go on in time until only the end of something that is on now is in view, and press Down. Drag the guide to tomorrow and thirty channels down, and throw it. Go to the end of the guide with its arrow, and back to now with the other one. With 300 channels, move the mouse quickly in circles over it: the highlight keeps up.

### DSK-15: Tab

- Tab goes to the next thing on the page that can be pressed, and Shift+Tab to the one before. After the last comes the first. Held down, it goes on. The highlight is always in sight.
- It stops at every button, and at every line of a menu and of the settings. A row of titles, a grid, a longer list, the guide and the timeline of a video are one stop each, where the arrows go on. In a row that leads to other pages, only the open one is a stop: going through a page never opens another.
- Over a photo, a book and a video, it brings the buttons first and then goes round them.
- In front of a page, such as in a menu or a question, it stays there.
- The arrow at the top left is only for the mouse, because Escape does the same (DSK-6). The slider for the sound is as well, because + and - do the same (DSK-8).
- On a TV with a keyboard, Tab does nothing.

**Check:** go to the tab of a library with an arrow. From there, with only Tab and Enter, get to a film, to its description, its cast and its menu, and to the person in the corner. Do the same backwards with Shift+Tab. Go through the settings, "Who's watching?", an album with its songs, the search, the guide, a photo, a book and a film that plays: each comes round to where it began.

### DSK-16: copying text

- What someone may want elsewhere can be marked with the mouse: a description and the facts below it, the name of a title and the lines under it, a biography, what is in a file, what went wrong, what a question says, and the version of the app. So can the addresses in all of that. A double click marks a word, and a third click the whole paragraph.
- Ctrl+C (Cmd+C on a Mac) copies what is marked, also while a field has the cursor. The menu under the other button of the mouse does too, and can mark all of a text first, also what is out of sight. Lines stay lines.
- The pointer shows where text can be marked. What opens or does something cannot: a click there stays a click. The first lines of a description open all of it, and it is marked there. An address in a list opens in a field, or in a question.
- The highlight stays where it is meanwhile, and the keys stay with the page. A click elsewhere lets go of what is marked, and so does going to another page.

**Check:** open the description of a film with a click, mark two paragraphs from the middle of one to the middle of the next, press Ctrl+C and paste them into another program. Press Down: the page moves. Copy the version from "About" with only the mouse. Copy all of a long licence from there too, and look at its end in the other program. Mark something, click on a button, and see that it did what it does. Ask for the wrong address of a server, and copy what the app says about it while the cursor is still in the field.

### DSK-17: one file for Linux

- Everyfin for Linux is one file, an AppImage, for PCs with a 64-bit processor from Intel or AMD. It opens from any folder. Nothing is installed, and nobody needs the password of an administrator.
- It runs on Ubuntu 22.04, Debian 12, Fedora 36, Arch, and what is newer or made from these. The system has to have GTK 3 and a graphics driver, as nearly every desktop does.
- Where it cannot run it says so in plain words, on the screen and in the terminal, and which package helps: the system is too old, or lacks GTK 3 or a graphics driver. Without FUSE, which opens such files, only the terminal says something. The README says what helps then.
- It starts as quickly as the same app in a folder, and the graphics chip decodes as it does there.
- Programs that put such files into the menu of the desktop find its name, icon and version in it. The window belongs to that entry.
- The next version takes the place of the file, and everybody stays signed in. Whoever removes the file and two folders, which the README names, has nothing of it left.
- About has the licences of everything in the file, also of what opens it.

**Check:** download it on Ubuntu 22.04, Debian 12, the newest Fedora and Arch, make it a program and open it. Play a film, and see in the playback information what decodes. Put it into the menu with Gear Lever, and start it from there twice: the second time the window that is there comes to the front, with the icon of the app. Open it in an Ubuntu 20.04, and where GTK 3 or the graphics driver was removed: a message says what is missing. Take `fusermount3` away and open it from a terminal, then in the other way that the README has for that. Remove it as the README says, and search the home folder for `everyfin` and `/tmp` for `appimage`.

### DSK-18: a small window

- Nothing is cut off, covers something else or is out of reach in a window as small as 640 by 360 points (DSK-1), whatever is open.
- A small window has the same form as a phone or a tablet of that size (PHN-1).
- What is only of use as a whole is drawn smaller where it does not fit: the pages for a PIN and for the code of another device, and those with a few lines to fill in, such as for a new password.
- Words and buttons come before pictures and titles. The picture of the next episode gets smaller. The one of the code for signing in goes where there is a button for the browser, which leads to the same page. The seasons to choose from have no title in a low window.
- Where there is no room for the names of all buttons over a video, those further to the right show only their sign. With more room the names are back.
- The playback information (PLY-15) stands clear of the arrow for going back. In a low window its graphs are beside the facts, so that it ends above the buttons. In the lowest ones there is no room for that, and it waits until the buttons are gone.
- Subtitles are above the button to skip an intro or the credits, where the window is too narrow for both side by side.

**Check:** make the window 850 by 480 points, and then as small as it gets. Go through the pages of the first line, open a film, a channel, "More" and the playback information, and all settings. Sign in with a code, enter a PIN, sign in another device, change a password, choose seasons to request, open the arrows for another device and the songs of an artist, and let an episode go on to the next one. Do that at the largest zoom level, too. Use only the mouse, and then only the keyboard. Make the window large again while a video plays.

## On phones and tablets

What is here goes for every phone and tablet, and for a computer where it says a window.

### PHN-1: the room a page has

- A page takes its form from the room it has and never from what it is shown on. Below 600 units across it is narrow, below 1000 it is middle, and from there on it is wide. Below 480 from top to bottom it is low as well. Half of a tablet, a phone, a small window of a computer and a high zoom level (ENV-6) are all the same to it. A TV always has a wide page.
- One unit is one point of the screen, at a zoom level of 100 %.
- With less room, margins and cards are smaller and stand closer together, and large headings give way more than small texts do. The usual text never has less than 16 units, and nothing less than 13. In a library, three posters stand beside each other on a phone held upright, and four on a tablet.
- Where a page is neither wide nor low, the arrow for going back and what is in the corner have a line of their own above it (PHN-8).
- Beside the places of the first page there is no clock where that is narrow.
- Turning the device, folding it and pulling at a window keep the page, its place, what is highlighted and what was typed.

**Check:** on a phone, upright and on its side, on a tablet, and in a window made as narrow as it gets, go through the home page, a library, a film, a series, the guide, the search and the settings. Nothing is cut off at a side, and what belongs together stands together. Put the app beside another one in every size that the tablet offers. Turn the device in the middle of a long library: the same titles are in sight.

### PHN-2: what the system has on the screen

- Nothing to read or to touch lies under the camera, the round corners, or the bars of the system, whichever way the device is turned. The picture behind a page goes up to the edge.
- A list goes on below the lower bar, and its last line ends above it. What is highlighted is never under it. Behind the three buttons that Android can have there it goes out into the dark, so that no word runs through them.
- On its side, rows reach both ends of the screen and begin clear of the camera.
- A zoom level makes no difference to how much is kept free.

**Check:** on a phone with a hole for the camera, turn the home page, a library, a film, an album and the settings to the left and to the right, and scroll each to its end. Do it with the bar for gestures and with the three buttons, and at 150 %.

### PHN-3: large texts

- Where the device is set to larger texts, everything grows as with a zoom level for as long as 320 units are left across, which is another 10 to 25 % on a phone held upright. Beyond that the texts grow alone, up to what the device is set to, and lines, rows and cards get as much higher.
- Only the rows of the guide keep their height, or there would be too few of them. Its texts grow by no more than a tenth.
- A zoom level that someone chose counts instead of what the device is set to.
- Nothing is cut off that can be read at the usual size.

**Check:** set the device to its largest texts and go through the pages of PHN-1. Set it back while the app is open: the page follows, at the same place.

### PHN-4: who is watching, on a device in a pocket

- The app opens with whoever used it last, also when several people are signed in and when that person has a PIN. Being out of sight, or lying there untouched, changes nothing about who is there, however long it is.
- A change to another person takes their PIN, as everywhere (PPL-1). Ending the app and opening it again is no way around that: someone who signed in without a password, or is the only one left after another was removed, still enters it. Until then nothing of theirs is heard either, in a car or by the key of headphones.
- Two settings are for those who want to be asked, and off until someone turns them on:
  - "Always ask for my PIN" belongs to a person who has one. It is asked for whenever the app opens with them, and when the app was out of sight for a minute or longer. Looking at a message costs no PIN.
  - "Always show who's watching" belongs to the device. The page with everyone is the first thing when the app opens, and after ten minutes out of sight. Whoever is chosen there enters their PIN if they have one, whether or not they want it asked for each time. With one person signed in there is no such setting and no such page.
- Both are in the profile of the person, in the settings (PHN-35). Turning the first one off takes the PIN, so that nobody does so who only holds the phone for a moment.
- With both it is first who, and then the PIN. Nobody is ever asked for two.
- While that is asked, no page of the person before can be seen, but what they play goes on: music, a TV that this device controls, and the car. It only ends when somebody else is chosen. A video that another device asks for meanwhile waits for the answer, as it does while the app is out of sight.
- A trailer in another app, and pages of the system such as the one for choosing a picture, do not count as time away for the first 15 minutes.

**Check:** sign in two people, one with a PIN, and start the app after each of them was the last one there: it opens with them. Hide it for an hour: nothing is asked. Turn on the first setting, play an album, hide the app for half a minute and for two minutes: the PIN is asked for the second time only, and the music never stops. Set another PIN and do that again: the new one is asked for. Ask from a computer for a film while it is: that begins after the PIN. Turn on both, and hide it for a quarter of an hour: everyone is shown, and one PIN is asked for. Choose the other person instead: the music ends. Remove one of the two: the page with everyone does not come any more.

### PHN-5: at home, outside, and on mobile data

- Whether a network costs something is what the device says about it. Mobile data usually does, and so does a Wi-Fi that somebody marked that way, such as that of another phone. On an iPhone and an iPad, Low Data Mode is such a mark.
- There are three choices of quality for videos: at home, away from home, and on mobile data, which goes for every network that costs something, also at home. A device that can be on mobile data says "Wi-Fi" with the other two. Music has one for everywhere and one for mobile data, and there the lower of the two counts. Each of them can be the best there is, as fast as the connection allows, or up to a number. With those for mobile data stands what an hour takes.
- Until someone chooses, everything is the best at home, a video is as fast as the connection allows elsewhere, and so is all on mobile data. Whatever someone chose stays as it is.
- As fast as the connection allows means:
  - A video begins with what this network has carried within the last hour, or the last five minutes when it was too slow and trying it out costs nothing. If nobody knows, it is tried out away from home on a network that is free, and at home the best is taken. On mobile data nothing is ever tried out: a video begins with 3 Mbit/s there, which is 1.4 GB an hour, and the least with which the server still makes 1080 lines.
  - It gets less before the picture stops, as soon as what waits to be shown would be used up within 25 seconds. If the first seconds show already that the line is too slow, that takes about five seconds.
  - It gets more once there was room for a while, but only as much as the line has shown to carry, and never more than 8 Mbit/s on mobile data, which is 3.6 GB an hour. For music that is 1.5 Mbit/s, so a CD comes as it is.
  - A file that needs no more than that comes as it is in the end, when it has at least a third more than what the server makes of it, and the line plenty of room.
  - What needs little, such as a song, says nothing about how much more the line carries, so the next film begins with 3 Mbit/s all the same.
  - A gap or a tunnel says nothing about the line, so the quality stays.
  - It does not go to and fro: a quality that was too much rests for 5 minutes, then for 10, 20 and 40. The first time that is over as soon as the line carries four times as much, as for someone who comes out of a cellar.
  - Nobody sees it change on Android: what has come in already plays on, and the rest comes with the other quality. Where the player has to be opened again for it, as on a TV, a computer, an iPhone or an iPad, and everywhere for the file as it is, the next seconds of it are on the device beforehand, so the picture is gone for as long as the player takes to close and open: about a second, and up to three when the line falls so far that there is not enough time for that. With a server that takes more than ten seconds to begin it can be five, and about ten when a film begins on a line that is too slow for it, because then nothing waits to be shown meanwhile. It goes on where it was, or repeats a few seconds. That has to be worth it: it gets less only when no more is left than what is watched while the other quality gets ready, and not at all when the line is good again by then or the server does not hand it out. It gets better every five minutes at most, on a line with plenty of room and with a server that is well ahead or done, and not when the line falls again while that gets ready. A better one that came to nothing is tried again after a minute at the earliest. Less that was not needed after all does not count as a quality that was too much.
  - A song gets less only when it would stop otherwise. The next one gets better again, because a gap in a song is heard.
- That does not concern someone who chose to have the original file, someone for whom the server converts nothing, channels, and what is still being recorded. They keep to the rules of PLY-7: less only once the picture has stood still, and the client says so. For films on a Chromecast it only says what they begin with.
- How fast a line is gets tried out only away from home, on a network that is free, and never while something plays.
- When the device goes over to another network, everything follows at once and nobody has to do a thing:
  - The server is looked for at all its known addresses. Whether that is at home is asked again, also when the address stays the same, as it does with one address for everywhere.
  - A video goes on at the same place, in the quality for the new network. It is opened again only when that makes a difference for this file, or when nothing more comes in. The original stays when someone chose it by hand, and for someone for whom the server converts nothing. From one mobile network to the next, and when mobile data comes back after a gap, a film goes on with the quality it had and follows the new line from there. A paused one stays paused.
  - A song plays to its end as it is, and the next one has the quality for the new network. If nothing more comes in, the song is opened again at the same place.
  - What was cut off goes on as soon as there is a network again and the server answers.
- Without any network, what has come in already plays on.

**Check:** with a phone and a server that has one address for everywhere, play a film of more than 8 Mbit/s at home and switch the Wi-Fi off: it goes on at the same place, and the playback information says 3 Mbit/s, and up to 8 after a while. Nothing of that change is seen or heard. Slow the line down to 2 Mbit/s in the middle of the film: it never stops, and says less than that a minute later. Take the line away for 20 seconds: the film plays on, in the same quality. Switch mobile data off and on and make the line fast again: the quality goes up as before. Play a film of 4.5 Mbit/s on a fast line: after five minutes the playback information says that it is the original. Do the first of these with an account for which the server converts nothing: the film plays on as it is. Watch a channel on a line of 0.5 Mbit/s: it gets less, and the client says so. On a TV at home, choose "As fast as the connection allows", play a film of 26 Mbit/s for a minute and slow the line down to 10: the picture is gone once, for no more than three seconds, and the playback information says 8 Mbit/s. Jump back and on after that. Do the same for ten seconds only: nothing changes. Listen to music for two minutes, then start a film: it begins with 3 Mbit/s. Choose "Up to 1.5 Mbps" for mobile data: it stays with that. Go back home: the film is as before. Do the same with a song: nothing is heard of it. Look at the server's log: on mobile data nobody asks for `BitrateTest`. Switch everything off for a minute during a film, and touch nothing.

### PHN-6: starting, bars and leaving on Android

- From the touch on the icon until the first page is there, the screen has the colour of the app, from Android 12 on with its icon. It is never white. Launchers that paint all icons in one colour can do so with this one.
- The bars of the system stay where they are, and the page goes on below them. What is in them is light, by day and by night.
- Back on the first page leaves without asking. From Android 13 on, pulling at the edge there shows the home screen behind the app before the finger is lifted, where Android has that. Letting go in time changes nothing.
- Whoever comes back finds the app as they left it, at once, whatever had opened it, and also when Android has taken its page in the meantime. When it has ended the whole app, that is as on a TV (ATV-1). After somebody has swiped it away it starts from the beginning.
- Nothing about the device starts it anew: turning, folding, half of the screen, a keyboard, another language, larger texts, day and night.
- A video never makes the screen flicker by changing its rate. Everything else moves as smoothly as the screen can.
- It asks for no permission until somebody wants what needs one: the camera (PHN-33), and the line that shows how far a download is (OFF-3).

**Check:** start the app from the home screen, with the phone set to light and to dark. Pull at the left edge on the first page, hold, and go back again; then let go further in. Install a new version, press "Open" there, go to a library and back, leave with Back on the first page, and come back: nothing starts anew. Open a film, leave with a swipe up, and come back. In the developer settings switch on "Don't keep activities" and do that again. Turn the phone during a film, and put the app beside another one. Swipe it away and start it.

### PHN-7: what plays, at the lower edge

- While music plays, a strip at the lower edge has its picture, its name, who plays it, and how far it is. It is there where a finger is in use and in every narrow window, on every page but a video, a photo, a book and the page of the music itself. Everywhere else the sign in the corner stays (MUS-1), and so it does when a mouse alone is used on a wide page.
- It has pause and the next song, and from a tablet on the song before as well. For a book those are its chapters and files (PHN-23). A tap beside the buttons opens the page of the music, and so does pulling the strip up.
- While songs are on their way it says so, and when one cannot be played it says why.
- Pages go on under it and end above it, so nothing at the end of a list stays covered. On a phone on its side it is short and stands at the end of the edge.
- A message of the app stands above it on a phone, and above the keyboard while one types. On a tablet messages stay in the corner at the top.
- With a keyboard, down leads there from the end of a page. Up and Back lead back.

**Check:** play an album on a phone, go back, and scroll the home page, a library and the album to their ends: the last line can be read and touched. Stop and go on in the strip, go to the next song until there is none, open the page of the music with a tap and by pulling. Turn the phone. Add a title to a playlist: the message does not cover the strip. Do it on a tablet, and in a window of a computer that is made narrower and wider while it plays.

### PHN-8: a way back on every page

- Every page but the first has an arrow at the top left, exactly one, which stays there while the page scrolls. It is 48 units across for a finger and 40 for a mouse. Where the page has no margin for it, what scrolls goes out under it instead of running into it, and a picture behind the page goes up with it.
- On a phone on its side it stands beside the page, in a column of its own, unless the phone is so small that the page needs that room.
- It is clear of the camera and of the buttons that a window has on an iPad.
- Holding a finger on it leaves everything and goes to the start of the first page. A page on which something was begun is asked first, as with Back.
- A tap beside a menu or a question closes it, on a phone as well.

**Check:** on a phone, open a series from a library, a season, an episode and someone from its cast. Scroll down on each: the arrow stays, and no word runs through it. Hold it: the home page is there, at its top. Begin to move a title of a playlist, and do it again. Turn the phone. On an iPad, make a window small: the arrow is below its buttons.

### PHN-9: menus from below

- On a narrow page every menu and every question comes from below and is as high as what is in it, with the page in sight above it. From nine tenths of the page on, it scrolls. What there is to press at its end, such as the answers to a question, stays in sight below what scrolls. With more room menus are at the side, as on a TV, and questions in the middle. On a phone that lies on its side, both are at the side.
- All answers to a question are in sight. Those that do not fit into one line go below each other, and two to a line where the page is low. Only where texts are so large that the answers would leave no room for the question, all of it scrolls as one.
- A finger pulls it down, from anywhere on it. Where it holds a list, that goes to its top first and the menu follows with the same movement, and back. Let go of after a third, or thrown, it closes, and otherwise it returns. A tap beside it and Back close it as well. A screen reader finds "Close" after everything that is in it, wherever it stands.
- A menu that opens from another takes its place, with an arrow at its top for the way back. Nothing ever lies over a second one. The menu of a title is gone once something in it was chosen.
- It stands above the keyboard, and takes another form when the device is turned, with everything in it as it was.
- What can be done with what a page shows is one white button over the whole line and up to four tiles below it, each with its sign and its word. The last tile is "More" where there is more than that. Texts too large for tiles make full buttons of them, below each other.
- Where a list would get less than 700 units beside what it belongs to, as with a season, a playlist or the programme of a channel, that stands above it: the picture left, the words right, what can be done below. All of it scrolls away with the list. The page begins at its top.
- No word is cut in two. What a menu offers goes on in more lines where it does not fit into one, also at the side of a larger page: under a finger nothing is highlighted, so nothing runs past.

**Check:** on a phone held upright, hold a film: its menu comes from below. Pull it down by its list and up again without letting go, then throw it down. Play a film, open "More" there and "Play on another device" from that, and go back with the arrow. Turn the phone while a menu is open. Sign out and cancel. Open a season and a playlist with some hundred songs, and scroll to the end. Do it again with the largest texts, and with a keyboard. With VoiceOver, open the menu of a film and leave it by "Close", held upright and on its side. On a TV nothing has changed.

### PHN-10: fingers

- After a touch nothing is highlighted: no frame, no name that is brighter than the others, and no arrows at the ends of rows. A page never waits for a highlight to say something.
- A tap opens a card or a line. What someone goes on with, the next episodes, all episodes of a season or series, and what is on TV now have a play sign on their picture. A tap on such a picture plays at once, and one on the name beside or below it opens the page. A screen reader finds two things there.
- Holding a card, a line or a button does what holding OK does on a TV. It can be felt where the device has something for that, and is never a tap as well. Whoever moves the finger away before that scrolls instead.
- The first tap on a page counts, however soon it comes. Only when it comes within 0.4 seconds, and in the very place of the tap that opened the page, it is the other half of that and does nothing.
- A tap that stops a list opens nothing.
- Whoever pulls a page down that is at its top loads all of it again, such as a series with its episodes. That goes for every list, also one with little in it, apart from the guide. A sign comes down with the finger and is bright once that is far enough. What was there stays until the new version is, and when none comes, a message says why. A menu or a panel does not load anything: pulling is for closing it.
- Everything to press takes fingers on 48 points each way. Where less than that is drawn, the gaps around it belong to it, and what is closer to the finger counts. Nothing looks different or stands elsewhere for that. The letters beside a long list are the only things smaller than this: they are one strip, 48 wide, to slide along (PHN-25).
- A row of buttons that is wider than the page stays where it was pulled when one of them is tapped.
- At its ends a list gives way as others do on the same device. There is no bar at its side for a finger, and on a phone or a tablet no loudness of our own and no screensaver.

**Check:** on a phone and on a tablet, tap through the home page, a library, a series and a season: nothing is ever framed. Tap the picture of an episode, go back, and tap its name. Throw a library, tap to stop it, and tap again. Hold a title until the menu comes, and lift the finger: the menu is still there. Hold another and slide away. Tap a title and, as soon as its page is there, something else on it. Tap twice quickly in one place: one page opens. Pull the home page, a library and a film down, once a little and once far, and again in flight mode. Tap just below the names at the top, and just beside each button of a film. With TalkBack or VoiceOver, go through a row with play signs.

### PHN-11: a keyboard or a mouse on a tablet

- What someone used last counts, and changes with every press. There is nothing to set. Keyboards, mice and fingers can come, go and take turns while a page is open, and it stays as it is.
- After a finger, the first key that would move the highlight or press what has it only shows where it is, and that is always something in sight. The next one moves it. Over a video, where nothing is highlighted, the first key does what it is for. Keys for the volume and those of a shortcut do too.
- A touch takes the highlight away again, and has as much room beside small things as every one after it (PHN-10).
- A mouse and a touchpad do what they do on a computer (DSK-4), with the pointer, the bars and the arrows that belong to that. The first touch takes them away. Only the wheel over a video does nothing: how loud it is belongs to the device.
- Text can be typed on a keyboard and on the screen in turns, in the same field.

**Check:** connect a keyboard and a mouse to a tablet. Open a library with a finger, scroll it a few screens down, and press Down twice: the first time a title in sight is framed, the second time the one below it. Touch the page: the frame is gone. Move the mouse: titles light up under it, and its other button opens the menu. Switch both off in the middle of a page, and go on with fingers. Play a film with a tap, and press the space bar: it pauses. Type half of a name in the search on the keyboard, take a letter back, type the rest on the screen, and press Down: the first title is framed.

### PHN-12: going back with a finger

- Under a finger a page comes from the side, over the one before it, and what plays comes from below. It takes a quarter of a second. Languages that are read from right to left have it the other way round.
- Pulling from the edge of the screen goes back. The page stays under the finger, with the one before it beside it, and goes when it is let go of past a third of the way, or quicker in that direction. Otherwise it comes back. The page of the music is pulled down, from anywhere on it. Where the device has no way back of its own, as on an iPhone, a page can also be pulled from its middle, unless something there moves sideways itself, such as a row. A finger that begins the other way, or up or down, scrolls what is there.
- A finger does one thing at a time. On a line, such as the one of a book, it moves the mark and nothing else, also where the line begins at the edge. While it pulls a page back, what is on that page stays as it was, the guide too.
- Where Android watches the edge itself, it does the same with its own gesture.
- No page ever stays half open: not with a second finger, a call that comes in, a device that is turned, or another page that opens meanwhile.
- What fills the screen (a video, a photo, a book) stays where it is while someone pulls, and so does a page on which something was begun. An arrow at the edge lights up as soon as letting go counts. Then they do what Back does, so a page may ask first. A menu or a question goes before the page behind it.
- On a phone with Android, Back at the top of the home page leaves without asking, and music goes on. From another place it leads home first, and further down the home page to its top. An iPhone has no Back there.
- With "Reduce Motion" of an iPhone, or "Remove animations" of Android, pages fade or are there at once, and the arrow at the edge takes the place of the movement.
- TVs and computers keep the short fade.

**Check:** on a phone with Android that uses gestures, on one with three buttons, and on an iPhone: open a series, a season and an episode, and go back from each with a slow pull, a quick one, and one that turns round. Let go halfway. Begin to move a title of a playlist and pull. Open a menu and pull. Play a film and pull: the picture does not move. On an iPhone or with three buttons, take the mark of a book at its first page and move it to the right: the book stays. Open the guide from its card, pull it a little from the edge and upwards at once, and let go: the page comes back, and the guide shows what it did before. On an iPhone, scroll a long page with a thumb that starts to the left. Play an album and pull its page down. On Android, scroll down the home page and go back twice: the first leads to the top, the second leaves, and the album is still to be heard. Do some of it with movement switched off in the settings of the device.

### PHN-13: home on a phone or a tablet

- Where a finger is at hand, and in every narrow window, home begins with what someone was watching last: its picture, its name, one line of facts, and buttons to resume it, to play it from the start, and for everything else. One press after opening the app it plays. A press on its name opens its page.
- Without anything begun that is the next episode, and without one the newest film. Someone who has none of them has only the rows.
- The row that it comes from begins with the second. Its picture goes up with the page.
- It says the same however far someone scrolls and whatever is highlighted. All of the page is one list, which can be pulled down from anywhere to load it again. While it is still on its way, its place is kept free, so that nothing moves when it comes.
- On a phone on its side there are only the rows. Whoever turns it stays at the row they were on.
- With a remote, or a keyboard and a mouse in a large window, what is highlighted is described above the rows, as ever.

**Check:** on a phone, watch part of a film, close the app and open it: one press on "Resume" goes on with it. Scroll down and up: the head is the same. Turn the phone: the rows alone, and the same one in sight, also after turning it back. Watch all that was begun to its end: the next episode stands there. Do it on a tablet, held both ways, and in a small window of a computer with the keys: the first press on OK plays. On a TV nothing has changed.

### PHN-14: the places of the app

- A narrow page has the places in a bar at its foot, and one that is low down its side: Home, Libraries, one that everybody chooses for themselves, Search, and the face of who is watching with their name. Everywhere else they are in the line at the top, all of them, as on a TV.
- The one to choose is any library. It is what is on TV until then, without that the music, and without both the first library. It is changed by holding it, or in the settings of home, and is the same on every device of a person. Once that library is gone it is as if nobody had chosen.
- Libraries has all of them in the order that a person gave them, with their pictures and how much is in each, and below them the favourites and what else there is to discover, with how many requests wait. A library opens as a page of its own with an arrow. Libraries is lit for everything that is in there.
- Each place of the bar stays as it was left: how far it was scrolled, which part of it was open, what was searched for. One that nobody sees asks the server for nothing, however long, and loads once what has changed when it is opened again. Only home hears at once of what was watched or added, so that it is right when someone comes back.
- Pressing the place one is in leads to its top, which is now and the first channel in the guide. From there it loads what is new, and Search begins with an empty field.
- With the keys, up from the top of a page leads to the places in every form. In a bar, down from its end does too.
- The strip with what plays stands above the bar, or beside the places at the side.
- On a tablet home goes out under the line at the top while it scrolls, so that the places can be read, and with the keys the row that is lit stands below it.
- A small sign at the face says that nothing is noted (PPL-8), or that this person watches together with others (DEV-3).

**Check:** on a phone, scroll home, go to Libraries, to Live TV and back: home is where it was. Press Home: it goes to its top. Press it again: the sign for loading comes. Do the same with the guide pulled to the evening and some channels down. Search for something, look at home, and come back: it is still there. Hold the third place and choose another library. Open Libraries, one of them, and go back. Turn the phone in each place, scrolled a little and scrolled far, and turn it back: what was in sight still is. Leave live TV open at each of its parts, go home for some minutes and look at what the server is asked for: nothing. Do it with music on. In a window of a computer, make it narrower and wider in one of the places: it stays open.

### PHN-15: another person in two taps

- The face in the bar, in the line at the top and in the corner of a page opens what is about that person: play on another device, watch together, sign in a TV with the digits it shows, note nothing of what is watched, and the settings. Below it, nearest to the thumb and always in sight, is everyone who is signed in here. Who is there has a ring, and whoever has a PIN a lock. With one person alone there is only the way to add another. Where a page is low, or texts are so large that there would be no room above them, everyone comes first instead, and all of it scrolls as one.
- A tap on somebody changes to them at once, from every page. The face in the bar says so. Whoever has a PIN is asked for it in the same place, and a wrong one or going back leaves everything as it was, also the music. When it is right, what the person before them played ends, and none of their pages is left to go back to.
- Whoever is there already is not asked again. Whoever the server has signed out signs in again first.
- What is said about being asked after a while (PHN-4) goes before all of it: then neither the faces nor the PIN of somebody else are there, only the question.
- With the keys it begins at the next person, so two presses are enough there as well.

**Check:** with three people of whom one has a PIN: from home, from a library and with music on, change to the one without in two taps. Change to the one with, type a wrong PIN, go back with the arrow, by pulling and with a tap beside it: the same person is there, and the music goes on. Then the right one: home of that person, no music, and Back leaves the app. With seven people, all of them can be reached. On a phone on its side, with the largest texts too, everything in the sheet can be scrolled to. With the server switched off, start the app and open the sheet before the message comes: the settings open from it all the same. Put the phone away for a while in the middle of typing, with "Always show who's watching" switched on: the question is there and nothing else. On a TV the menu under the face is as it was.

### PHN-18: a video, upright and lying

- Held upright, a video stands at the top of the page. Below it are its name, its line, the buttons, and then what else there is: the rest of the queue, or what is on the other channels now. A tap on one of those plays it. All of that stays, and turns dim after 5 seconds without a touch. A touch still does what it is for at once.
- Where a picture leaves less than 300 points below it, the same things lie over it, and go after 4 seconds. That is what decides, not the kind of device: a phone that is turned, a half-open one and an app beside another one change from one to the other while the video plays on without a jump. What was open stays open.
- "Full screen" turns a phone, also when its own turning is switched off, and takes the bars of the system away. Whoever then holds the phone that way and turns it upright again is back below, unless turning is off: then the button beside it leads back. Back does so too, before it leaves the video. Leaving the video gives back everything: how the phone turns, its bars and its brightness. A tablet fills its window and is not turned.
- There is never more than one white button: Skip intro, Next episode or Go to live. It stands at the lower right of the picture, also while the controls are away. It never covers another button, on small phones and with large texts too.
- A menu begins below the picture, so that it stays in sight while someone chooses. On a page that is low it comes from the side.
- Subtitles are smaller on a small picture, but not by as much as it is, and they grow with the texts of the device. They are never under the controls or a button.
- A channel that fails says so on its picture, with one arrow back above that and what else can be done below. With large texts the rest of the page makes room for it.
- TVs, and windows that are used with a mouse, keep the bar they have.

**Check:** play an episode upright, let it be until the lower part turns dim, and press −10: it goes back at once. Turn the phone ten times: the video never stops, and the controls are right each time. Do it with a menu open. Press the button for the whole screen, turn the phone along and back. Press it again and go back twice: first the rest is there, then the page from before. Do it once more with turning switched off on the phone, and go back with the button. Do the same with a phone that opens, half open too, and with the app beside another one. Wait for "Skip intro" with the controls hidden and tap it. Take the largest texts of the device, and subtitles on. Open a channel, tap another one in the list, go back a minute and tap "Go to live".

### PHN-19: fingers on a video

- A tap shows the controls or hides them. It never pauses.
- Two taps on the left or the right third go back or on by as much as is set for it. Every further tap adds to that, and a sign says how much it is. Two taps in the middle pause. The controls stay as they were before.
- Pulling the line takes everything away but the picture of the place and its time. Pulling sideways on the picture does the same, only finer: all across it is 90 seconds. Back to where it began, nothing happens, and it can be felt. A pull right after some taps goes on from where they lead. One that is still held when the next video begins is over.
- While the picture fills the screen, a pull up or down makes it brighter on the left and the sound louder on the right. "Playback" in the settings switches that off. Where only the keys may change how loud it is, as on an iPhone, there is just the left one.
- Holding a finger on the picture plays at double speed until it is lifted.
- Pulling two fingers apart fills the screen, and pushing them together shows all of the picture again.
- The lock takes all of this away, for a phone in small hands. Any touch then says how it ends: "Hold to unlock". Going back says so as well, and so does any key but those for the volume. What needs an answer, such as a video that fails, unlocks it.
- What begins at the edge of the screen is for the system: going back, going home, the notices. One finger does one thing, and a second one ends it without a jump.
- Everything here has a button too, or a key of the device.

**Check:** on a film, tap once and once more. Tap twice on the right, four times on the left, and twice in the middle. Pull the line far and back to where it was. Pull across the picture. Lying, make it dark and quiet, leave the film: the phone is as bright as before. Hold for a while. Pull two fingers apart. Lock it, press Space on a keyboard, and give it to someone else for a minute. Pull from each edge, and pull down the notices. Do it with an iPhone too.

### PHN-20: a video in the small window

- Whoever goes to another app or to the home screen while a video plays takes it along in a small window, where the device has one. In it is nothing but the picture and its subtitles. "Playback" in the settings switches that off, and the button for it in the video is there all the same.
- Coming back, the page is as it was. Only menus are closed, for which the window has no room.
- A video that is paused is not taken along. Closing the window, switching the screen off, and leaving in any other way pauses, as on a TV.
- Nobody is asked who they are because of the time a video was in there (PHN-4).
- Where the device does not let the app do it, the button says so. Where there is no such window, there is no button.
- On an iPhone or iPad the window has the picture alone. The app draws the subtitles, so they are not in there, and "Playback" in the settings says so. The page of the video stays where it was, says where its picture is, also that it has no subtitles there, and brings it back with "Watch it here". The window has the buttons of iOS for pausing and jumping, and the next episode comes into the same window.

**Check:** play a film with subtitles, go to the home screen and open another app: it plays on in the corner. Come back by the window. Pause and leave: nothing stays. Close the window: the film is paused where it was. Lock the phone while the window is there. Switch it off in the settings and use the button. Forbid it in the settings of Android and press the button. On an iPad, press the button and stay in the app: its page says where the picture is, and has its controls. Pause and jump in the window. Let an episode end in there, and close the window: the next one is paused in the app.

### PHN-21: channels and the guide under a finger

- On a page with less room than a TV, live TV opens with the list of channels, and the guide comes second. Someone who chose in the settings where it opens gets that everywhere, except for the guide on a device with very large texts: its own grow by a tenth at most, or hardly anything would fit, so the list of channels opens there. The guide is still one tap away.
- Each channel has two halves there: number, logo and name with how long it goes on, and what is on with a line for how much of it is over and what comes next. A red sign says that it is recorded. A tap watches the channel, and holding it opens its menu. What is over gives way to the next by itself, and the list stays where it is.
- Which channels are listed, such as the favourites, holds for the list and the guide. A phone or a tablet keeps that for the person, because it ends an app out of sight without a word. A TV and a computer list all channels when the app starts.
- None of the parts of live TV asks the server for anything by the clock while a video or another place of the app is in front of it. What came due meanwhile is asked for once when someone is back. This holds on a TV too.
- The guide of a small page has the number of a channel below its logo, and half an hour is as wide as a name needs. It is pulled with a finger. A pull keeps to the way it began: through the channels or through time. It can be thrown, slows down as a list does, and ends at a whole channel and a whole half hour. A tap on it while it moves holds it and opens nothing.
- The button with the day has the hours of the evening too: now, 20:00, 22:00 and midnight, and the days after that. On another day the name of that day stands above the channels.
- A phone that is turned shows the guide from the same channel and the same time on, wherever a finger has been on it.
- A tap on a programme opens a sheet: what it is, when, and since when it is recorded. Its one white button watches it live, or records it when it comes later. From the start, Record, Record the series, Stop and everything else are above that. The sheet stays when its row leaves the list behind it, such as a recording that is over, and still leads to everything. A tap on the logo of a channel watches at once.
- On a phone on its side the parts of live TV and the tools share one line, so that the guide has five channels in sight.
- What is being recorded now stands first among the recordings, with a button for its beginning and one for live. In a small window of a computer the keys go to its name first: OK opens its page, and holding it the menu with everything else, such as stopping it. It can be pulled along the line of the video, and the button "Go to live" leads back (LTV-2). When the server does not say what is being recorded, the page asks again by itself, and so does pulling it down.
- A series that is recorded has its settings above what is planned, in one list.
- The keys and a mouse do in all of this what they do on a TV and at a desk.
- A screen reader finds each channel and each programme of the guide by itself: its name, its channel, when it is, and whether it is recorded. A double tap does what a finger does there, and one that stays opens the menu. Its way to scroll goes on by what was in sight, through channels and through time. A TV says what its highlight is on, as before.

**Check:** on a phone, open live TV and tap a channel. Go back, choose the favourites, end the app from the list of open apps, and find them there again. Choose all channels, pull the guide askew to the side and up, throw it both ways and tap to stop it. Tap a programme of five minutes, one that is on and one of tomorrow: each opens its own sheet, and only the button watches it. Leave a sheet open until its programme is over. Open one from the recordings, stop that recording in the web app, and go on to its details. Turn the phone in the middle of tomorrow, once after a pull at the right edge of a phone on its side: the guide still begins at the same time and channel. Record something that is on, open the recordings, watch it from the start, pull the line to the middle and press "Go to live". Do it on a tablet held both ways, with the largest texts of the phone, and across midnight. Switch TalkBack or VoiceOver on, go from programme to programme in the guide, scroll it, and record one of tomorrow.

### PHN-22: a channel by its number, with a finger

- The key with the digits is beside the channels, above the guide and in the video. It opens a sheet with large digits, and above them what has the number so far, with what is on there.
- It goes by the rules of LTV-1: to the channel after two seconds, at once when no longer number can match or on "Watch". Where nobody has the number 10, that is the way to 10.1 and 10.2: both are there to tap, and the first one is watched by itself.
- While a screen reader is on, the sheet never goes by itself after a pause, because finding the next digit takes longer. It waits for that, for "Watch" or for a tap on a channel.
- A point can be typed, and the last digit taken back. A number that nobody has says so, and the sheet stays for another one. Pulling it down forgets the number.
- With fingers there is no highlight to move, so a number leads to the channel itself from everywhere. A keyboard types into the open sheet as well, and without the sheet as on a TV.
- In the video the sheet stays below the picture.
- A small window of a computer has the same keys for the mouse.

**Check:** with channels 1, 10.1, 10.2 and 11, tap 1 and wait; 1 and 1; 1, 0 and wait; 1, 0 and a tap on the second; 1, 0, point, and see both stay; 2. Type 99, and then a right one. Do it from the list, from the guide and over a channel, on a phone held both ways and on a tablet. Connect a keyboard and type a number without opening the sheet. With TalkBack or VoiceOver on, type 1, wait for ten seconds, and type another 1.

### PHN-23: the page of what plays, under a thumb

- Held upright, everything is in sight at once, on every phone and with the largest texts, because the cover takes what the rest leaves. Below it are the name, who plays it and the heart, then the line with its times, five buttons with pause in white, and as quick things the lyrics, the queue, the sleep timer and "More". Where the largest texts leave no room for their words, they are signs. The way to other devices is at the top right.
- On a phone on its side the cover has one half and all the rest the other. A tablet on its side has the page of a TV, with pause in white under a finger.
- It comes up from below, and pulling it down leaves it. The arrow at the top left points down for that.
- Lyrics take the place of the cover, which stands small above them. A tap on a line goes there in the song, and they wait while someone reads on (MUS-3). When a song has none, its button says "No lyrics" and stays where it is, so that no other button moves with the next song.
- An audiobook has buttons that go back and on by the seconds chosen in the settings, and, where it has chapters or several files, those to the one before and after. The name of the chapter stands above the cover. Chapters and speed are quick things. None of the large buttons goes to the start of the whole book by mistake, also on a tablet on its side and in the strip: there the one before and the one after are chapters and files too, and a book of one part has neither. With a remote or a mouse on a wide page they stay as they are for songs.
- The strip at the lower edge (PHN-7) says for a book which chapter it is and how much is left of it. It goes with the end of the queue, when the music goes on with another device, and when someone else takes over.
- When a song cannot be played, the reason stands where its album was.
- A screen reader hears where a video, a song or a book is, and goes along its line in steps. That is so over a video, on this page and on the one of another device (PHN-28).

**Check:** play an album on a phone with little room, such as 360 by 640, and use every button. Do it with the largest texts, with a song with lyrics and one without, and with the phone on its side. Go to a line of the lyrics, scroll ahead, and wait. Pull the page down, open it from the strip. Listen to a book with chapters: go back 30 seconds and one chapter, and look at the strip. On a tablet, go back one chapter in the strip and on the page of the book, held both ways. Send the music to another device and take it back.

### PHN-24: the queue under a finger

- It is a sheet that is no higher than its songs need, opens at the one that plays, and says how many there are and how long all of it takes. Beside the cover of a tablet on its side it stands as on a TV. The videos that are lined up are the sheet of PHN-18.
- A song that is pulled by its grip goes to another place, and the others make room. What plays next changes only once it is let go. When another song begins meanwhile, the one under the finger stays there.
- A song pulled to a side leaves the queue. For seven seconds a word brings it back to where it was, also in the order it has without Shuffle. Once it was shuffled anew meanwhile, it comes anywhere after the song that plays. The song that plays cannot be pulled out.
- A tap plays a song, and its three dots or holding open its menu.
- At the foot are Shuffle, Repeat, saving it as a playlist, and clearing it. The song that plays goes on through all of them. With keys they come below the last song.
- It goes away with the last song. Whatever was opened from it since, such as the page of an artist or the line for the name of a playlist, stays.
- In a group (watching together) the group decides. A song that was pulled out comes back until the group has let it go, and no word promises to undo that.
- With hundreds of songs it opens and scrolls as quickly as with ten.

**Check:** with an album playing, open the queue, pull the last song to the top and one from the middle out, and bring that back. Let a song end while another one is held by its grip. Shuffle, turn that off, repeat, save it as a playlist, and clear it. Do it with 300 songs, and in a group with somebody else.

### PHN-27: signing in on a phone or a tablet

- Nobody sees any of this at every start: the app opens with whoever used it last (PHN-4). It is there when nobody is signed in, when the server has signed somebody out, and for those who want to be asked who is watching.
- People come first, as large faces with their names, and nothing else but one button to add someone. That goes for those who are signed in here, and at the very first start for those the server shows to anyone. All of them fit across the screen, and the page scrolls. A server that needs more than three seconds to say who is there has the lines for a name and a password meanwhile, and the faces come above them when it has said so.
- A tap on a face goes in: at once, after the PIN, or after the password on a page with that face, one line and one button. At once is for somebody of whom the server says that they have no password. A server like 12.4 no longer says that of anyone, so there everybody gets the page, and its line says that it may stay empty. Somebody who has a password by now although the list says otherwise gets it too, with the refusal.
- The lines for a name and a password open with "Add someone", or where the server shows nobody. People it shows who are not signed in here yet are above them as small faces, and a tap on one fills in the name.
- Nothing asks for a second device by itself. The number of Quick Connect is behind "Use a device that is signed in", with its QR code for another phone. Before that no number is asked for. A button beside the number opens the page for it in the browser of the phone, for those who sign in there in another way than with a password.
- "Add someone" leads to the server that everyone here is on. The line with its address has the way to another one. With several servers it is the list of them.
- The address of a server is typed with the keys for addresses. The button goes over the whole line and shows that it is busy. What is wrong stands below the line, and what was typed stays there. Going back calls the try off, and nothing opens by itself afterwards.
- A refusal stands at the lines in light red and names the server and the person. When no password was typed, it says that. After a wrong password the line stays as it was, marked, so that what is typed next takes its place, and the eye shows it. Enter goes on to the next line, and signs in from the last one.
- While someone types, the line in use and the button are above the keyboard, also when the faces above them arrive later. On a phone on its side the two lines are beside each other for that. Turning the phone leaves what was typed.
- A password manager can fill in both lines. It is only asked to keep what has let someone in, and nothing when someone goes back during the try. On the page of one person it learns their name too, so it keeps the password under that.
- Someone the server has signed out finds their face and the line for the password. A server that does not answer says so over the page, which stays open below, with the way to try again and to another address. It says so only while someone looks at that page or at the number of Quick Connect, never over another page.
- A server with one address at home and one for outside is looked for behind the page. What was typed stays when it answers at the other one, and a password and the number go there. When another server has taken its place, that one never gets what was typed.
- Holding a face, or the other button of a mouse, opens what can be done with that person. In "Manage people" a tap does the same, and whoever is there stays signed in meanwhile.
- A small window of a computer has the same pages. With more room they are those of PPL-1 and PPL-6.

**Check:** remove the app from a phone, install it and start it. Choose the server, a person with a password and one without, with a wrong password first. Do it again with the address typed by hand, once wrong. With one person there, add another: once with a face above the lines, once with a name, and once with the number on a device that is signed in. Use the keyboard of the phone and look at the button while it is open, held both ways, and turn the phone in the middle of a password. Let a password manager fill in the lines, and look at what it wants to keep after a wrong password. End someone's sign-in in the dashboard and open the app. Switch the server off, choose somebody who is signed out, and switch it on again. With an address at home and one for outside, leave the home, press "Add someone" and type at once: the lines keep it, and it works. Do the same with the number. Connect to an address where nothing answers, go back before it says so, and wait. Do it all with the largest texts, on a tablet, and in the smallest window of a computer with the keys alone. On a TV and in a large window everything is as before.

### PHN-30: music out of sight, on Android

- Music and audiobooks play on when someone goes to another app, switches the screen off, or swipes the app away. Swiping it away while they are paused ends everything, also with a car connected, where one touch then goes on. A video plays on in its small window only.
- Among the notices and on the lock screen Android shows the song with its picture, its line, the songs before and after, pause, the heart and Shuffle. Where there is room, Repeat is there as well. Half a second after another song begins it says so. A tap on it opens the app, on the page that was left. For that nobody is asked for a permission, because Android shows what plays without one.
- An audiobook has other buttons there: 30 seconds back and on in the place of the ones before and after, and the speed, which goes to the next one with each press.
- The phone is kept awake, and its Wi-Fi with it, only while music plays, or waits for a server that is away for a moment or for the end of a call, and from a press on play until it is known what comes of it.
- After ten minutes of pause out of sight all of it is let go of: the notice, the line to the server, and the place among the devices one can play on. The next look at the app shows the music where it was. A call is no pause, however long it takes.
- What was heard last can be started again from the player of the system, and with the play key of headphones: after that, after the phone was restarted, and when Android has ended the app. It goes on at its place without the app being opened. The system has its name and picture from this device, so that they are there without a server. A film never begins that way, and while one waits for somebody who looks, the key begins nothing. Once that film is over or closed, the key begins the music again.
- Pulling out the headphones pauses, and so does a call, after which it goes on by itself (PLY-14). While somebody else only says something, such as where to turn, it is quieter.
- Only what Android trusts can see what plays and steer it: the system itself, a car, a watch, and the apps that somebody lets read their notices. Any other app is turned away and learns nothing.
- Choosing another person ends the music of the one before. After signing out nothing is left to go on with.
- A TV has none of this: no notice, and nothing that runs out of sight.

**Check:** play a playlist, switch the screen off, and leave the phone alone for an hour: it plays from song to song, and the server has all of them as played. Look at the lock screen each time a song changes. Press the heart and Shuffle there, and see both in the app. Play a book, go back and on from there, and change its speed. Swipe the app away while it plays, and go on from the notice; pause, and swipe it away again: the notice goes. Do that with a car or a watch connected, and press play there: the song is on the lock screen again, and plays to its end with the screen off. Restart the phone and press play in the player of the system, then do it with the button of headphones only, once with the screen off for a while before, and once after a film was watched to its end and the app left. Pause and wait for a quarter of an hour: the dashboard of the server does not show the device any more. Pull out the headphones, take a call, and have a map say where to turn. Take a call of more than ten minutes with the app out of sight: the music goes on after it. Sign out: nothing is left. `adb shell dumpsys power` lists the app only while something plays, and on a TV `adb shell dumpsys activity services` never does.

### PHN-16: pages about one thing

- On a page with less room than a TV, what is above the rows is as high as what it says. The name goes on in more lines, and the facts take as many as they need. The name stands in its place from the first moment, whatever the server adds later.
- Of a story there are three lines, and two of a series or on a low page. A tap on it opens all of it.
- With the largest texts of the device the button to play is still in sight when the page opens. The tagline, the ratings and who made it make way for that, and all but one line of the story. They come with the rest of the story.
- On a narrow page the white button takes the whole line under the story. It says what it plays and how much of that is left, such as "Resume S2 E3, 24 min left". Below it are up to four quick things with their names, the last of them "More" where there are others. Version, audio and subtitles have a line each, with what is in force, and a tap on one opens the choice.
- On such a page the seasons of a series are names in a line that scrolls, and the episodes of the open one stand below each other as part of the page. Each has its picture, its name, how long it is or how much of it is left, and the start of its story. A tick says that it was watched, and a bar how far. One that is not out yet says when it comes. The page opens with the season that goes on.
- Of a long season the page has the episode before the one that goes on and those after it, 24 at first. In place of the others stands "12 earlier episodes" or "38 more episodes", and a tap on that puts them there. What someone saw before is there at once when they come back to a season.
- The first tap on a season shows it, and a tap on the open one leads to its own page.
- When the episodes do not come, that is said in their place, with a button to try again. The rest of the page stays.
- Cast, similar titles and the rest come after the episodes. Nothing of it hides behind a tab.
- With 600 units or more, a series has its episodes beside each other, as on a TV. Turned to its side, a phone shows the seasons and the row with the episode that was in sight. Turned back, the page is where it was, or at the episode that someone went to meanwhile. A playlist and a season go on from the lines that were in sight as well when their picture moves from above the list to its side or back. A page that is low has its buttons in one line. Where icons are the same, as with genres, their names stay and the line scrolls.
- An album has its cover beside its name, its buttons below that, and then its songs with their numbers, and all of it scrolls as one. A tap on a song plays from there on (MUS-2), its three dots and holding open its menu, and a tap on the artist leads there. On a tablet on its side the cover and the buttons stay where they are, and the songs with everything after them go up beside those.
- An artist has their photo beside the name, below that the story and the buttons, and then the first five songs as lines, with a way to all of them.
- The titles of a collection are part of the page and scroll with it. Someone from the cast has their photo beside their name, and what there is to read below that.
- A screen reader says first what the page is about, with its facts, and then the story, which it can open. That and the title of each row are headings, so it can go from one to the next. Of a card it says the name once, and whether it was watched, and of a programme or a channel whether it is or will be recorded.
- In a playlist that someone may change, each line has a grip at its end. Pulled by it, the line lies under the finger, the others make room, and near the top or the foot the list goes on by itself. The line stays where it is let go, and goes back when the system takes the finger away. A grip that is only touched moves nothing, also near the top or the foot. Nothing else on the line moves it, and the grip does nothing else, also while the server is still busy with another line.
- Each line of a playlist has a button with three dots for its menu, which is what holding it opens: playing from there and the page of the title, and for someone who may change the list moving it and taking it out.

**Check:** on a phone held upright, open a film that was begun: its white button says how much is left, and plays from there. Open its story, its audio, and "More". Open a series whose next episode is far into a long season: the line right below the seasons offers the earlier ones, and the next one is there without scrolling far. Tap the picture of an episode, come back, and tap its name. Bring the earlier ones and the later ones. Go to another season and back. Scroll to the end. Do it in flight mode with a season that was not open before, and try again without. Pull a song of a playlist from the first page to one far below, and one back to its place, then take one out with its three dots. Do all of it on a phone on its side, on a tablet, and with the largest texts. With a screen reader, go through a series by its headings, and hear which of its episodes were watched. On a TV nothing has changed.

### PHN-17: the sheet of a title

- Holding a title on a narrow page opens a sheet about it, wherever it is: its picture and its name, its year and its length, and how much of it is left. Below that are up to four quick things, such as marking it as watched, and then all else that can be done with it, in lines. "Play" or "Resume" stays in sight at its foot.
- It is there at once, with what the card says. What only the server knows joins it below.
- "Details" opens the page of the title. Everything the sheet can do can also be done there.
- What is on marks itself, such as the heart of a favourite. After something is done the sheet goes away.
- "Home" is the last line, and leads to the first page from however deep. It is under "More" on the page of a title as well.
- "On the internet" has the sites that the server knows the title from, such as IMDb, and opens its page there in the browser. Whoever looks after the server finds "Edit in the browser" as well, which leads to the page of the server for the texts and pictures of that title. Computers have both in their menus, TVs have neither.
- With more room it is the menu at the side, as on a TV.

**Check:** on a phone, hold a film on the first page, in a library, in a search and in a row on the page of another film. Mark it as watched and hold it again: the tick is on. Hold an episode that was begun: it says how much is left, and "Resume" plays from there. Open a film on IMDb and come back. Open a series, a season and an episode, then "More" and "Home". Do it with the largest texts, and on a small phone: "Play" is in sight throughout.

### PHN-25: a library in the hand

- Above a library stand its name and how many titles there are. The name leads straight to the other libraries, on a sheet with all of them. With one library only it is just a name.
- What is done with the list stands in one line that goes up with it: the order, the filters, shuffling, and all else behind the last button. On a tablet it stays above the list, as on a TV. A library of music has the same line, with playing and shuffling what the list has.
- Three posters stand beside each other on a phone held upright, two with large texts, four on a tablet and six on one on its side.
- A finger slides along the letters at the side. The one it is on shows large beside it, and the list goes there as soon as the finger rests a moment, without loading what is in between. The letter of what is in sight is lit. One that nobody has leads to the next title. Where the letters have no room for all, every second one is a dot and can still be chosen.
- In an order other than that of names, a letter shows only its titles, once the finger is lifted.
- The filters are a sheet, with a button at its foot that says how many titles there will be with what is chosen so far. It leads there from any depth. Going back does the same as ever.
- Whoever turns the device in the middle of a list keeps the titles they were at in sight. Whoever comes back from a title finds the list where it was.
- When titles further down cannot be loaded, the foot of the list says why for as long as they are missing. The list goes on under a finger, or as it was thrown, when they fail and when they come.

**Check:** on a phone, open a library of thousands of titles, slide down the letters slowly and quickly, and lift the finger at N. Throw the list, stop it, turn the phone and turn it back. Open a title and go back. Tap the name and choose another library, there again, and go back. Open the filters, tick two genres and "Unwatched", and watch the number: it follows each tick, and an earlier one never comes back. Press it. Take the server away and throw the list on: it does not stop, its foot says that the server cannot be reached, and the titles come once it is back. Do it all on a small phone, on its side, and with the largest texts. The server is asked for the lists that were stayed at, and for none that were passed.

### PHN-26: the search in the hand

- The field stands at the top of the page, with the keyboard of the device from the first moment. The key at its corner is the one for searching.
- What is found appears while someone types, in rows by kind, what is on TV among them. The name of a row leads to everything of its kind where there is more, here and on every other page of rows.
- The keyboard goes as soon as somebody scrolls, and a tap into the field brings it back. A button in the field empties it, and so does a second press on Search.
- Where nothing is typed yet, there are the searches that led somewhere before, and something to pick.
- It looks everywhere. For whoever comes from a library it can also look in that one alone, and somebody who opens the search from the page of a library begins there. What was typed stays with either. A library that is being looked in is still offered beside one that was opened since.
- Whoever goes elsewhere and comes back finds what they typed and what was found, without the keyboard over it. With nothing typed the keyboard is there again.

**Check:** on a phone, open the search and type one letter without touching the field first. Type on quickly over a slow line: what is on the page always belongs to what is in the field. Scroll, tap the field, type something that nobody has, and empty it with its button. Open a film from there and go back. Go to Libraries, open one, go back and to the search: it offers that library. Choose it, and Everywhere again. Turn the phone while words are typed. Do it on a small phone and with the largest texts.

### PHN-28: the phone as remote control

- What the same person has on elsewhere, such as their TV, stands at the lower edge of every page a few seconds after it began: the name of the device, the title, how much is left, and a button for pause. It goes when it stops there. Nobody has to choose anything for that, and what is played on the phone still plays on the phone.
- What plays on the phone itself comes first there. Of two TVs it is the one that is there already, and then the one that moves. A device that was chosen (DEV-2) is always there, also with nothing on.
- A touch opens its remote: the line, seconds back and on, pause, the tracks, the loudness, and the arrows with OK, Back and Home. An arrow that is held goes on. Below them are Type, Number, Guide and More. All of it is in sight on every phone, upright and on its side, with larger texts too. Where there is little room, the loudness has two buttons at the arrows instead of its line. Only the largest texts make the page scroll.
- A device that knows fewer buttons has fewer there. Without arrows, the picture of what it plays has their place.
- **Type** opens the keyboard of the phone. Each letter is in the open field of the TV at once.
- **Number** asks for the number of a channel as on every page of live TV (PHN-22), and the TV goes there. **Guide** opens the guide on the TV.
- **Continue on this phone** goes on with it here, from the same second and with the same tracks, and ends it there. The queue comes along where it is known: Jellyfin 10.11 says what a device has in its queue, 12.4 does not, and then only what this phone sent there is known. Else a series goes on with its next episodes, a song with the rest of its album, and anything else ends. A channel goes on as it is now. The other way round, "Play on another device" over a video sends it to the TV.
- The keys at the side of the phone make the TV louder and quieter while this page is in front, and the phone on every other page. While something plays on a device that was chosen, they are for that device everywhere (PHN-36). Where a phone keeps its keys to itself, as an iPhone does, they are always for the phone.
- When nothing plays there any more, the page stays for whoever is using the arrows. When the device goes away, the page closes and says so.
- While nobody sees the app, it asks and hears nothing about other devices, also with the remote open. Only a device that was chosen goes on being heard while a phone shows what it plays (PHN-36). Whoever comes back finds the remote up to date after a moment.

**Check:** play a film on a TV and open the app of the same person on a phone: the TV is at the lower edge within a few seconds. Pause it from there. Open the remote and use every button, also a held arrow through a long list, and type into the search of the TV. Go to a channel by its number and open the guide. Turn the phone on its side with its texts at 130 %, and everything is still in sight. Press the keys for the loudness on that page and on another one. Continue on the phone, and send it back to the TV from the video. Stop the film with the remote of the TV: it goes from the phone. Do it with two TVs, with a channel, with a song of an album that was started on the TV (the next song follows on the phone), and pull the plug of the TV while the page is open.

### PHN-36: another device from the lock screen, on Android

- What plays on a device that was chosen (DEV-2), a Chromecast or a TV with this app, is on the lock screen and among the notices like music (PHN-30): its title and picture, the name of the device, its line, pause, and the titles before and after. It stays there while the phone is in a pocket, also when the app was swiped away, and says what is on when an episode follows by itself.
- The keys at the side of the phone make that device louder and quieter, whatever is on the screen, and with the screen off. Android shows a slider of its own for it.
- A phone that is put away while a Chromecast is still on its way shows at once what is to play there. It goes there all the same, and pause calls it off. When the device does not answer, the notice goes.
- An episode may take its time to begin, because the server converts it first. The one before it is shown until then, for three quarters of a minute at most.
- The phone keeps its line to the device for that. It lets go of it once nothing plays there any more, or after ten minutes of pause. What plays there goes on without it, and whoever opens the app finds it again.
- What somebody has on elsewhere without having chosen that device here is on no lock screen, and takes no keys.
- An iPhone or iPad shows nothing of it outside of the app, and neither does a computer.

**Check:** choose a Chromecast over a film, and switch the screen of the phone off at once: the film begins on the TV, and the lock screen has it. Send an episode to a TV and switch the screen of the phone off. Make it louder and quieter with the keys. Wait until the next episode begins: the lock screen has its name. Pause it there, and go on. Swipe the app away: the notice stays, and pause works. Do it with episodes that the server has to convert as well. Stop a film with the remote of the TV: the notice goes within a few seconds. Stop an episode the same way: it goes within a minute. Leave a film paused for a quarter of an hour: the notice is gone, and the app has it at its place when it is opened. Send music to a speaker and leave the phone alone for an hour.

### PHN-29: photos and books under a finger

- Photos stand three beside each other on a phone, from one edge to the other, under the day they were taken on. With more room there are more of them. They begin with the newest, and with days for as long as the list goes by time. Everything above them goes up with them.
- A photo fills the screen with nothing over it, also nothing of the phone. A touch brings its name, its buttons and the way back, and the next one takes them away.
- A pull takes the photo along, with the next one at its side. A short one lets it come back, a quick one is enough. At the first and the last it gives way only a little.
- Two fingers make a photo larger around the place they touch, as smoothly as they move, and one then moves it about. At its edge the next pull turns to the next photo. Two taps come close to that place, and two more show all of it. It is sharp there after a moment.
- Pulled down, the photo goes, and the list is where it was. When someone has gone far through the photos, it is at the one seen last. The list also stays where it is when something in the library changes, such as a photo that was just marked.
- A video among them has a mark in its middle, which plays it. In a slideshow it plays by itself, once, also when the phone is turned meanwhile.
- Turned with the phone, a photo stays the one it is, as large as it was, and is asked for in the size of that screen.
- A book turns with a pull, and with a touch at a side of the page. A touch in the middle brings the line through the book, Contents, Text size and Colours. In a book or a comic that is read from right to left, all of it goes the other way round.
- The text is as large as the phone wants its texts, until someone chooses another size. No line lies under the camera or under what the phone has at its lower edge, and none moves when the buttons come.
- A comic grows between two fingers like a photo, and with its button Zoom for whoever has only one to spare. On a tablet on its side it is an open book with two pages, until someone wants one. A strip is as wide as the phone and goes along with the finger, and on to the next page past its end. Pulled down to the end of the last one, the comic is read.

**Check:** open an album with thousands on a phone, throw it far, open a photo, pull through ten of them, mark one as a favourite, and pull it down: the list is at that photo. Pinch one, move to its edge, and go on. Turn the phone there. Play a video between two photos and come back. Start a slideshow with a video in it and turn the phone while that plays. Read a chapter with pulls and with touches, change the size of the text in the settings of the phone, and turn the phone. Read a comic from right to left, one on a tablet on its side, and a strip.

### PHN-31: choosing several titles

- In a library, a list and a library of music, the menu of a title has "Select several". From then on a tap chooses a title or takes it out again, and opens nothing. On a small page the last button of the tools has it too. On a computer, a click with Ctrl held down chooses at any time.
- What is chosen has a tick and a frame, in the list wherever it is scrolled to. The foot says how many there are, with "Select all", which goes for titles that nobody has scrolled to as well. All are 500 at most, and it says so where there are more.
- At the foot are Watched, Favourite and Playlist, each for all of them. When all are watched already, the button takes that back. Behind More are a collection, taking them along, and for whoever may do that joining films as versions of one, looking for their information again, and deleting. Nobody finds a word there for what they may not do. "Delete" comes only when the server lets this person delete each of them, and asks first.
- What was done is said at the foot, with "Undo" for seven seconds, and with a screen reader until something else is done. That brings back exactly what was: how far each film had been watched, and for a series which of its episodes had been. What was put into a playlist or a collection goes out of it again. Deleting cannot be undone.
- When it takes longer than a moment, the foot says how far it is and has "Stop". What is done by then stays done and can be undone.
- With another filter, or a letter that leaves others out, nothing is chosen any more: nobody does something to titles that are not in the list. Another order changes nothing about what is chosen.
- When some of them fail, those stay chosen, and a message says how many and why. The others can be undone all the same. Without the server none of the others has to wait for that one by one.
- Going back, the cross at the foot and taking out the last one end it. Going to another place of the app and coming back does not.
- With keys, OK chooses, holding it opens the menu of all that are chosen, and down from the end of the list leads to the foot. On TVs there is none of this.

**Check:** on a phone, hold a film, choose "Select several" and five more, scroll far and choose another. Mark them as watched, look at two of them, and undo it. Do the same with a series of which three episodes were watched and one was begun: after "Undo" these are as they were. Choose all of a library with 200 titles, make them favourites, and stop it half way. Put four songs into a playlist and undo it. Delete two films, as somebody who may and as somebody who may not. Turn off the Wi-Fi and mark three. Choose all, then only those that nobody has watched: none is chosen. Choose three films, delete one of them on another device, and mark them: the other two can be undone. Turn the phone while some are chosen, go to Search and back, and then back. Do it on a tablet, on a computer with the mouse and then with keys only, and with a screen reader, which says of each title whether it is chosen.

### PHN-32: a picture of one's own

- On a phone and a tablet the profile in the settings has "Add a picture of yourself", or "Change your picture" where there is one. It opens what the device itself has for choosing a picture. The app sees the one that was chosen and no other, so nobody is asked for a permission.
- The picture then stands behind a round hole, as everybody will see it. A finger moves it, two make it larger, and it always fills the hole. It begins with the middle of the picture. Turning the device changes nothing about what is in the hole.
- A photo stands as it was taken, however the phone was held for it. The largest photo of a phone opens without the app running out of memory. What cannot be read says so, and another one can be chosen there.
- "Use this picture" sends that part alone, no larger than anybody sees it. From then on it is their face everywhere: on this device, on all others and in the official apps. "Remove picture" takes it away again.
- When the server cannot be reached or refuses, a message says so, and the picture is still there as it was moved.
- Whoever may change nothing about their account is not offered any of it. A TV has no pictures to choose from, and computers do not have it yet.

**Check:** on a phone, add a picture out of the photos: one held upright, one with the phone on its side, a panorama and a screenshot. Move it, make it larger, turn the phone, use it, and look at the first page, at the page with everyone, at a TV with the same person and at the web page of the server. Change it for another one, go back from the choice of the phone without one, and remove it. Choose one with the Wi-Fi off. Do it on an Android phone from before 2021 and on an iPhone.

### PHN-33: signing in a TV with the camera

- The page of "Sign in a TV" has the picture of the camera above the six digits and their keys, all in sight at once at every size and either way up. Whoever scans need not type, and whoever types need not scan.
- Nobody is asked about the camera before they want it: a button "Read the code with the camera" stands in the place of the picture, and only that has the phone ask. After a no the button is still there. Where the phone no longer asks, a line says that its settings can change that, and a button opens them. Whoever comes back from there with the permission finds the picture.
- On a device without a camera the page is as before, with the digits only. The app installs there and on TVs all the same.
- It reads the code that the app shows on a TV, a computer or another phone, also from the side of the couch, in a dim room and with the phone held any way round. The code may be of a version that has one number only.
- A code says who is to be signed in where: the sheet of PHN-34 opens. The same code asks once and not again while it stays in sight.
- A code for a server that nobody on this phone is signed in to says so and names it. Any other code is passed over without a word. Nothing that was read is opened, and nothing is ever sent to the address in a code.
- The camera is on only while someone looks at the page, never behind another one or out of sight. Its pictures stay on the phone and none is kept. When another app takes it, or it does not start, a line says so with "Try again".

**Check:** open the page on a phone and press the button. Say no, then yes. Scan a TV from the couch, from its side and in the dark, held upright, on either side and on its head. Scan the code of a menu and of a parcel: nothing happens. Scan a TV that asks another server. Turn the camera off in the settings of the phone and look at the page. Leave the app while the camera is on, and look at the sign for it at the top of the screen. Type the digits while the camera is on.

### PHN-34: letting in several people

- After a code was read, a sheet asks who is to be signed in on that device, by its name. It lists the people on this phone who are on its server. Whoever is watching is ticked already, or the only one there is. When an administrator has chosen somebody on the page before ("For Ben"), it is that person instead, or nobody while they have a PIN to enter here. A tap ticks somebody or takes that back, and one button at the foot says how many: "Sign in 3 people".
- Whoever has a PIN here enters it when they are ticked, except for the one who is watching. It stays on this phone, and the sheet says that nobody is asked for one on the other device. On a low page that scrolls with the people, so that there is always somebody to choose in sight.
- Below them are "Others on this server" when one of those people is an administrator: everybody the server knows. An administrator with a PIN has to have entered it for that, unless they are watching.
- Everybody gets a sign-in of their own. As many fit at once as the code has numbers, six, and the sheet says so when somebody ticks more. With a code that has one number, the next tick takes the place of the first.
- When somebody was not let in, a message says who and why. The others are in, and those who are not stay ticked for another try. Whoever goes back instead is told who is in. When all numbers were used or have run out, it says that and closes, because the other device shows a new code.
- What the other device does meanwhile is in PPL-6.
- The camera of the phone itself can open the same sheet, without a way through the app first. For that the QR code leads to a page of ours, `https://everyfin.org/in`, which Android opens in the app where it is installed. The sheet comes over whatever is open there, or after the question who is watching. One that is still open for another code goes, whatever was opened from it. When nobody on the phone is on that server, a message says so and names it.
- A phone without the app never sees that page: it goes on to the page of the server at once, with the number filled in, without a question and without an error. So does an iPhone, where the app reads the code itself. The page asks nobody for anything, keeps nothing, and what the code says never leaves the phone. Without a code behind it, or with an address that is none, it says what it is for. A server may also be known by a number, old (IPv4) or new (IPv6).
- Until the page is on the web, the QR code leads to the page of the server directly, as before.

**Check:** with three people on a phone, one of them with a PIN, sign all of them in on a TV and watch it. Do it with a wrong PIN first. As an administrator, sign in somebody who is not on the phone. As somebody else, see that nobody but those on the phone is listed. Tick seven. Wait ten minutes with the sheet open and then press the button. Have two phones let people in on one TV at the same time. Do it with a server of version 10.11 and with one of 12. Once the page is there: scan the TV with the camera of a phone that has the app, with the app closed and open, then with "Open supported links" of the app turned off, then with a phone without the app, with an iPhone, and with a phone that is not at home.

### PHN-35: the settings in the hand

- On a phone a page of settings begins with its name, and all of it scrolls as one. No name and no word is cut, whatever size the texts have: they go on in further lines.
- Above the settings there is a field to search them, on phones and tablets and in a small window. It finds a page by its name, and every setting on any of them by the beginning of its words: "wifi" finds "Wi-Fi". First come those whose own name has the words, then all others of a page that is called so. Each says which page it is from and what it is set to, and a tap does the same as there. What someone may not change, or what this device has not, is not found. Whatever takes a PIN on its page takes it here as well.
- What was found is above the keyboard, which goes as soon as a finger scrolls. Whoever comes back from a page that was found there finds the words and the list as they were. With every other letter the list begins at its field and its best match again.
- Under a finger the settings stay where they are when one of them is changed, also when that adds others or takes them away.
- The profile of someone on a phone or a tablet has their PIN: to set one, to change it and to remove it, and once there is one, "Always ask for my PIN". With several people there is "Always show who's watching". Each says in a line when that is (PHN-4).
- The subtitles are shown as they will be on the phone held on its side. That stays in sight above the settings that change it. On a phone on its side it is beside them, and with very large texts it goes up with them.
- The order of the libraries is changed by pulling a library by the grip at its end. "Move" is there as well, for whoever cannot pull.
- Nothing speaks of a remote, a screensaver or a clock where there is none.
- Whoever looks after the server finds "Look after this server" at the end of its page. It opens the pages of the server in the browser, at the address that the app has it at now. Nobody else is told of them. On a computer it is there as well, and on a TV it is not.

**Check:** on a phone, go through all pages of the settings with the usual texts and with the largest ones, held both ways. Search for "quality", "pin", "subtitle size" and for something that is not there, change something that was found, scroll through the list and type on, and open a page from there and go back. Choose a preferred language for the sound: "Other audio languages" comes, and the row that was tapped stays under the finger. Set a PIN in the profile, turn on "Always ask for my PIN", put the phone away for two minutes and come back. Turn it off again, with a wrong PIN first, and do the same through the search. Change the size and the position of the subtitles and watch the line above. Pull a library to another place, and look at the first page. On a TV and in a large window everything is as before.

## On an iPhone or iPad

### IOS-1: starting and leaving

- From the touch on the icon until the first page is there, the screen has the colour of the app. It is never white.
- Whoever comes back finds the app as they left it, at once. That goes for another app, the Home Screen, and a screen that was locked.
- When iOS has ended the app in the meantime, it starts from the beginning, with everybody still signed in. What the same person had on is there again, paused at the same place, as on Android TV (ATV-1). Nothing is there after somebody closed the app with a finger in the list of apps, or once someone else has used it.
- Out of sight nothing of the app runs but what IOS-9 names.
- When iOS runs short of memory, or the app goes out of sight, it gives up the pictures it keeps in memory. The page on the screen stays whole.
- The app has no button to end it. No app on an iPhone or iPad has one.

**Check:** start the app while the device is set to light colours. Open a title, go to the Home Screen, lock and unlock the device, and come back: the title is there. Begin a film, leave, open large games until iOS has ended Everyfin, and start it: the film is there. Do it again, but close Everyfin in the list of apps before: it opens on the home page.

### IOS-2: notch, bars and windows

- Nothing to read or to touch lies under the notch, the bar at the bottom or the round corners, whichever way the device is turned. What only looks nice, such as the picture behind a title, may go up to the edge, and a list scrolls through below the bar.
- An iPhone turns to every side but upside down, and an iPad to all four. The button that turns a video (PHN-18) is there on an iPhone from iOS 16 on, and on an iPad there is none, because its windows do not turn. A video that was turned that way goes with the hand again once the phone was held like that.
- While a video fills the screen, the bar at the top is gone, and the line at the foot goes until somebody touches the screen.
- On an iPad the app can have a window of any size that iPadOS allows. Where this window has buttons of its own, the page begins below them, also when they grow under a finger. In full screen that room is there for the page again.
- Turning the device or pulling at the window keeps the page, its place and what was typed.
- There is one window of the app, never two.

**Check:** on an iPhone with a notch, turn the home page, a library, a title, the settings, the search and an open menu to the left and to the right: all of it can be read and touched. On an iPad, make the window as small as it gets, pull it larger, and put it beside another app: the arrow at the top left never lies under the buttons of the window. Type half a word in the search and turn the device: it is still there.

### IOS-3: fingers

- A tap is OK. A finger that stays on something opens what holding OK opens on a TV, and lifting it does not press anything as well.
- Lists follow the finger, and go on by themselves after a throw. A touch stops them, and presses nothing.
- The keyboard of the screen comes when someone touches a field. It never hides that field, and nothing changes or corrects a name, an address or a password.
- Holding a finger on text that is typed brings the menu of iOS itself, with cut, copy, paste and whatever else iOS has there. Pasting this way needs no permission.

**Check:** sign in on a new device with fingers alone, upright and on its side: address, name and password stay in sight while they are typed. Paste the address. Throw a long library and stop it with a finger. Hold a finger on a title, and on a programme in the guide: the menu opens and stays when the finger is lifted. Hold one on a photo and on a page of a comic: it comes closer, and nothing turns.

### IOS-4: a keyboard, a mouse, a trackpad

- With a keyboard connected, everything can be done with the arrows, Return and Escape, and it has the shortcuts of a Mac (DSK-12), such as Cmd+F for the search. The keyboard of the screen stays away then.
- With a mouse or trackpad, the highlight goes along with the pointer, a click is a tap, and the other click is a finger that stays. Two fingers on a trackpad scroll in the same direction as in every other app.
- Both can come and go at any time.

**Check:** connect a keyboard and go from the home page to a title, to its menu and back, and to the search, without touching the screen. Do the same with a trackpad. Take both away: fingers do everything again.

### IOS-5: what stays on the device

- Sign-ins and settings are never copied: neither to iCloud, nor to a computer, nor when somebody moves to a new device. That one begins signed out.
- They stay when the app is signed again after its 7 days, and when a new version is installed over the old one.
- The server lists the device as "iPhone" or "iPad", because iOS does not tell apps what their owner calls it.
- The app asks for two permissions, each only once somebody wants what it is for: to reach devices on the local network (IOS-7), and to use the camera (PHN-33). iOS asks once. From then on only its settings change that, and it closes the app when somebody does so there.

**Check:** put the next version over this one, and let AltStore or SideStore sign it again: everybody is still signed in. Move to another device, or restore a backup there: Everyfin begins with its first page.

### IOS-6: the sound, and the lock screen

- Opening the app leaves music from another app alone. That stops when something plays here, and goes on when nothing follows here any more: at the end, after going back out of a video, after a theme song. It does not start in a pause or between two songs.
- The switch on the side of an iPhone does not silence a film or a song.
- A call, an alarm, Siri or another app pauses what plays. It goes on by itself only when iOS says so, and only if nobody paused it in between. When headphones are pulled out or go away it pauses, and waits for someone, also when there is a call after that.
- Music goes on with the screen off and behind other apps, from one song to the next. A video goes on in the small window (PHN-20) or stops there, and is there again, paused where it was, for whoever comes back.
- The lock screen, Control Centre, the keys of headphones and the Dynamic Island show and do what DEV-5 says. A film has buttons for jumps there, as far as those of the app go. A song has buttons for the next and the last one. A channel has neither and no line to drag.
- Music that was paused can be started again from the lock screen.

**Check:** play a podcast in another app, open Everyfin and look around: it goes on. Play a film for a minute, pause it, go on, and go back to the page of the film: the podcast only goes on after the last of these. Do it with the switch on the side set to silent. Set an alarm and have someone call while a film and while an album plays, hang up, and then once pause before the call is over. Pull the headphones out, or put AirPods back into their case, and let the alarm go off after that: nothing plays by itself. Start an album, lock the device for ten minutes, and use every button of the lock screen. Pause there, wait for five minutes, and play again. Lock it during a film: the sound stops, and the film is there, paused, when it is unlocked. Make a film brighter and go to the Home Screen: that is as bright as before, and the film is bright again when it is back.

### IOS-7: finding servers at home

- The page for choosing a server finds those at home by itself (PPL-3). iOS asks first whether the app may look for devices on the network, and that question says what for. Whoever takes a while to answer still sees the servers a few seconds later.
- Whoever said no is told so, and a button leads to the settings of the app, where it can be allowed. An address can be typed all the same, but iOS then keeps the app from every server at home, and the page says that as well.
- Each address of the network is asked by itself, 48 at a time, and all of them twice, because a question gets lost now and then. It stops when someone leaves the page. In a network of more than 254 addresses it only looks at those near its own.

**Check:** on a new device, wait 20 seconds before saying yes to the question: the server is listed soon after. Take the app off, put it on again, and say no: the page says that it may not look, its button opens the settings, and with the switch there turned on the server is found after coming back. Do it with the server switched off: it says that there is none, and says nothing about permission.

### IOS-8: what someone has set on the device

- Where all texts of iOS are set to be larger, those of the app are too, at once, up to the largest size. Everything grows as long as there is room for it, and after that only the texts do. That is the automatic zoom level (ENV-6), and whoever chooses another one gets that.
- With Reduce Motion, menus and the pages of books and photos fade in place of sliding, and long names do not run past.
- VoiceOver reads the name of everything that can be touched, in the order in which it is on the page, and says which tab is open and what is turned on. A double tap does what a tap does.
- Pages outside of the app, such as trailers (TTL-8), open in the app that belongs to them, or else in the browser. iOS shows a way back to Everyfin at the top.

**Check:** in the settings of iOS, set the largest text there is, and go through home, a title, the settings and signing in: no text is cut off in the middle of a line. Turn on Reduce Motion and open a menu. Turn on VoiceOver, sign in with a password, find a film and play it. Open the trailer of a film that only has one on the web, with and without the YouTube app.

### IOS-9: out of sight

- Within ten seconds after going out of sight without music, the app does nothing at all any more. Until then the server hears where a film was left, also over a slow line, and the connection for messages is closed. Nobody finds the device as one to play on after that.
- With music, it asks for no more than the next song, its picture and what the server has to know. With a video in the small window it goes on as if it was in sight.
- While titles are on their way, or a server waits for what somebody did without it, the app has what iOS gives it: half a minute after it went out of sight, and half a minute whenever iOS wakes it (OFF-5).

**Check:** play a film, go to the Home Screen, and look at its place on another device at once. Leave the app out of sight for a night: in Settings > Battery it has no time in the background. Do the same after an album, which has the time of that album there.

### IOS-10: playing

- Films, channels, recordings and music play as on a Samsung TV: from where someone stopped, with jumps, other sound, other speeds, and back to live.
- The picture turns together with the device, and keeps its shape.
- A film never plays without its picture or without its sound because the device cannot decode it. Then the server converts it.
- One song of an album goes over into the next without a gap, unless the server has to convert it or does not know how long the first one is.
- What someone does in the last seconds of a song counts for the next one as well, also when that has begun by then: a pause, another volume, or another order of the songs.
- What plays next begins without the pages of the app ever standing still, also when the server does not answer.
- A video whose length nobody knows, such as one that a browser recorded, plays from its beginning.

**Check:** `tool/test_ios_player.sh` passes. Play a film from the start and from the middle, turn the device, and jump in both directions. Go from one channel to the next ten times, wind one back and return to live. Play a running recording from its beginning. Play a video that `ffmpeg -i <film> -live 1 -f webm pipe:1 > <file>` made. Play an album whose songs run into each other. Pause it just as one of them begins. Mute a song from another device for its last 20 seconds and unmute it 5 seconds before its end: the next one can be heard. Take the next song out of the queue 5 seconds before it begins: it is never heard.

### IOS-11: what the device can play

- The app asks the device what it can play, and so do its settings ("What this iPhone can play"). There is no list of devices.
- HDR and Dolby Vision reach a screen that shows them as they are. On any other screen their colours look right.
- Interlaced channels show no combs.
- What the device does not decode is converted by the server.

**Check:** compare "What this iPhone can play" with what Apple says about the device. Play the test cards of HDR10, HLG and Dolby Vision 5, 7, 8.1 and 8.4 on an iPhone with HDR and on one without. Play films with DTS, TrueHD and Dolby Digital Plus. Watch a news ticker on an interlaced channel.

## Without the server

What someone has taken along to where the server cannot be reached.

## When something goes wrong

### ERR-1: never an empty screen

- When the client cannot start, it says so, with the reason, its version and what it knows about the device, so that a photo of the page tells enough. On a computer a button copies all that. "Try again" starts over, and Back leaves the client. The page needs nothing that may be what failed: no texts from a file, no settings, no answers of the device.
- A device that does not answer within 30 seconds counts as failed. A sign that it is still starting is there after half a second.
- A page that cannot be shown says so, and Back leaves it. Anything smaller that cannot be shown leaves a sign in its place, and the rest of the page works.
- Where the player itself does not start, as in an installation with parts missing, the client says that nothing can play, and not that something is wrong with the title or the server.

**Check:** make the device refuse to name its folder for settings in a test build, and see the page. Let it work again, and start with "Try again".

### ERR-2: a report to one's own server

- The client always keeps what it did lately, in memory only: errors, what was played and how, why the server converted it, and pictures on the screen that came late. About 300,000 characters, the oldest go first.
- "Send a report" in About hands it to the server of the person (`/ClientLog/Document`, as plain text), together with the version of the client, the device, what it can play, and the version of the server. Then the name of the file is on the screen, because whoever runs the server finds it by that. Nothing is sent before someone presses it, and nothing goes anywhere else.
- The same button is on pages that say something went wrong or cannot be played. Not where the reason is known, such as a server that is away or an account that may not do it.
- Tokens, passwords, PINs, keys in addresses, and what providers of channels put into the path are taken out before a line is kept. So are the addresses of the servers of everyone signed in here, also from what happened before they signed in, and every address that someone typed to find a server. What someone searched for never gets in, because others on the device may send the report.
- A server can be set to take no reports. The client says so.

**Check:** play a film, make another one fail, and send a report from the page that says so. Find the file in the dashboard under Logs: both are in it, and neither the token, the password nor the address of the server. Do the same right after the very first sign-in, with an address typed without its port. Search for something while the server restarts, and again while Seerr is stopped: a report does not have the word. Switch off `AllowClientLogUpload` in the server's `system.xml` and send another one.

## New versions

### VER-1: hearing of one

- The client looks for new versions by itself, about once a day on every device. There is no switch for that, so the README says what is asked, how often, and what GitHub sees.
- It asks for one small file beside the newest release, without a sign-in, and in the same words from every device: nothing tells one device or person from another, not even the version that runs. Nothing is asked and nothing goes ahead over a way without encryption.
- That costs nothing at the start. The first question goes out once the home screen has been there for a while, and never while something plays. When nobody answers, nothing is said, and the next question is a day later.
- A new version is offered once, with what is new in it. "Later" holds until the next version, or for a week. The offer comes on the home screen alone, while nobody presses anything: never over a video, music, another page or the question who is watching. While nobody can see the client, such as behind another app or in standby, it neither asks nor offers, and whoever comes back to it has a few seconds to themselves first.
- Where the device takes the app only from a computer or a shop, as an iPhone and the TVs of Samsung and LG do, nothing comes up. A line beside the version in the settings says which one is out.
- "About Everyfin" says which version runs, when the client last looked and what it found, and has "Look for a new version now".
- A version for development never asks, and neither does one that a shop has installed.

**Check:** put up a page with a newer version, and open the client five times within an hour: it asks for the file once. Press Later, and open it again: it is quiet. Play a film for a day: nothing is asked and nothing comes up. Do the same without internet. Read what goes over the line: there is nothing of the device, the person or the server in it.

### VER-2: installing one on Android

- "Install" fetches the file in the background and says how far it is. Whoever goes on meanwhile is asked again once it is there, and so is everybody where a film or music has begun by then, also one that somebody sent from their phone.
- Right before that it asks once more which version is the newest. One that was withdrawn since the client last looked is not installed, because Android never goes back to an older one. One that has come since is fetched instead.
- Nothing goes to the system before the free room was looked at, and the size, the checksum, the name of the app, its version and its signature are as they should be.
- The first time, Android wants the owner to allow it. The client says what to press there, opens that page, and goes on by itself when somebody comes back, also where Android ends the client for that. Android 7.1 knows only one switch for all apps, so there the client says as well to turn it off again afterwards.
- Whoever comes back from there within 15 minutes, or from the question of the system, is not asked for a PIN, or who is watching. When neither hid the client, going away counts as usual (PPL-1).
- From Android 12 on, the system does not ask a second time. Before that it does. In both cases nothing is installed without somebody having pressed "Install".
- Everybody is still signed in after that, and the file is gone. Where Android allows it, the client opens again by itself. Android 10 and newer do not, so it says beforehand that somebody may have to open it.
- When it does not work, one sentence says why and what helps: no internet, no room, a wrong file, a version that was withdrawn, a copy that somebody else has signed, a system that is too old, or a no to the question of the system. It is not tried again by itself. After a loss of power it is offered once more.

**Check:** with an older version, a newer one on a page, and somebody signed in, go all the way: allow it, come back, install, open it: the new version runs and the person is there. Then break the line halfway, fill up the disk, put up a file that was signed with another key and one that is not what the page says, take the new version off the page after it was offered, say no when the system asks, and take away the power in the middle: a sentence each time, and the old version goes on working.

### VER-3: on a computer

- The same offer, with "Open the download page" instead of "Install". The client never replaces its own files.

**Check:** press it on Linux, a Mac and Windows: the page of the newest release opens in the browser.
