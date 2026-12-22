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

## Getting around

### NAV-1: every library can be reached

- The top bar scrolls when there are more libraries than fit. The chosen one is always fully visible.

**Check:** with 14 libraries, move to the last one and back.
