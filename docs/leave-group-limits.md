# Leave group: three cases where the server and the screen can disagree

Written 2027-01-01 from the code (`app/lib/social/social_client.dart` `leaveGroup`, `social_service.dart`
`leaveGroup` and `deleteMyData`, `firestore.rules`). None has been seen with a real player. **The
group-limit rules (#150) stay unpublished until the fixes below are live.**

## Background

Leaving is one server transaction per group: the player's results in the group and their membership go
together, or not at all. That holds while there are at most 499 puzzle days, which is until late
October 2027. After that the oldest results go in an earlier transaction of their own, so a failure
between the two would leave a member without those old results; leaving again finishes the job. Two smaller notes are updated afterwards, separately: the player's own list of
groups (`quota/{uid}`, which the limit of 20 counts) and `users/{uid}.groupIds`.

## 1. A leave can go through late

**When:** the request is sent and no answer arrives within 20 seconds, because the connection dropped
or is very slow.

**What the player sees:** "No answer yet. You may still leave this group once the server gets your
request. Check Friends again later." The group is still in the list. Later it may be gone, without
another tap. The message says so, and nothing is half deleted (see Background).

**What can go wrong:** the player changes their mind and keeps playing in the group, and then finds they
have left. A result they post before the late leave lands is deleted with the others; one posted after
it is refused, because they are no longer a member. Either way the group does not show that game.

**Proposed fix:** remember on the device that a leave is unanswered. Show "Leaving…" on that group, post
no results to it, and ask the server on the next visit: still a member means offer "Try again" and
"Stay"; not a member means show "You left". Small: one saved value and one extra state. No rules change.

## 2. Freeing the slot is best effort

**When:** the leave succeeds, but the second write to `quota/{uid}` fails or takes over 5 seconds. Also
after every late leave from case 1, because the app has stopped waiting by then.

**What the player sees:** almost always nothing. With the live rules there is no limit to hit. With the
rules published, a full list of 20 that holds a group already left is cleaned by the app itself: on the
next create or join it compares the list with the groups the player is really in, drops one that was
left, and tries again (`group_quota.dart`).

**What can go wrong:** that cleaning needs four more answers from the server. If one is lost, the
player sees "check your connection and try again" although their connection may be fine now. Trying
again continues from there. The count of groups *created* is meant never to go down, so leaving does not
give back a creation.

**Proposed fix:** do the comparison when the Friends tab opens, so that the list is right before the
player needs the place. Small, no rules change. Putting the list into the leave transaction itself would
be stricter, but then a player whose list is missing or damaged could not leave at all.

## 3. "Delete my data" can report a failure and still finish

**Done.** The app now says what the server has confirmed, and remembers a deletion that stopped.

**When:** a player in several groups deletes their data and an answer does not arrive, or a group
refuses. Groups are cleaned one after another, and the profile is deleted last.

**What the player sees:** "Deleting…" with the group it is on. If it stops: how many groups are
confirmed ("Deleted from 3 of 5 groups"), and that the rest, including the display name, may still be
stored. Settings and the Friends tab offer to finish it on later visits; Friends also offers "Keep my
data", which forgets the deletion (what was deleted stays deleted).

**How:** a saved value with two counts, written before the first delete request and removed after the
last. While it is there no result is posted, and no group is created or joined. A refusal by one group
does not stop the others; no answer does.

**What can still happen:** an unanswered request goes through later; the next attempt asks the server
and counts it. The saved value is on one device, so another device does not know about it.

## Which first

Case 3 was first, being a privacy promise, and is done. Then case 1. Case 2 repairs itself, so
it does not have to block publishing the rules; it is the only one of the three that the rules affect.
