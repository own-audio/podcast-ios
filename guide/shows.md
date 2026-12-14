---
title: Shows
nav_order: 5
description: "The Shows tab in own.audio Podcasts: every show you follow, grouped by source, and each show's page and settings."
---

# Shows

## The Shows tab

Every show you follow, as a grid of pictures. With more than one source, the shows are grouped
under the source they come from (**This Device**, or a server's name). A source that doesn't
answer says **Can't be reached right now**.

- **+** (**Add a Show**) follows a show by its [feed address](getting-started.md#follow-a-show-by-its-feed-address),
  or imports every show in another app's OPML file with **Import from Another App** (see
  [Move your shows from another app](getting-started.md#move-your-shows-from-another-app)).
  On an own.audio server, **Share with the family** lets everyone in your family see the show
  and its episodes; off, it is yours alone.
- **Sort** (in the toolbar's menu): **Title**, **New Episodes First** or
  **Recently Followed**. The app remembers your choice.
- Pull down to check for new episodes.

The server switch on [New Episodes](new-episodes.md#the-toolbar) also decides which sources
the Shows tab shows.

## A show's page

![A show's page](images/3-show.jpg){: width="300"}

Tap a show to open it: the picture, the title, the author, the source, the show's description,
and its episodes, newest first. The picker above the episodes filters them: **All**,
**Unplayed** or **Downloaded**. Pull down to refresh just this show.

Where Discover uses an own.audio catalog, the bottom of the page has **Similar Shows**, a row
of shows like this one that you don't follow yet (see [Discover](discover.md)).

The **⋯** (**More**) menu at the top has:

| Item | What it does |
|---|---|
| **Show Settings** | This show's own settings, below. |
| **Website** | The show's website, when the feed gives one. |
| **Share Feed** | Shares the feed address, to send to someone or open in another app. |
| **Who Can Listen…** | Which family members may hear the show. Only for the family's admin on an own.audio server; see [Who can listen](#who-can-listen). |
| **Unfollow** | Asks first. On this iPhone, the show's episodes, positions, downloads and Up Next entries are removed. On an own.audio server the show leaves the library for everyone it was shared with, and the confirmation says so when the family's translations of its episodes would be deleted with it. |

On an own.audio server, only whoever followed a show, or a family admin for a shared one, can
unfollow it. Shows from an Audiobookshelf server can't be unfollowed from the app; manage them
on the server (removing a show there removes it for everyone).

## Show Settings

Changes take effect when you tap **Done**; **Cancel** leaves them as they were. The one
exception is **Share with the family**, below.

| Setting | Choices | Default | What it does |
|---|---|---|---|
| **Show in New Episodes** | on / off | on | Off: the show's new episodes don't appear in New Episodes. |
| **Add New Episodes to Up Next** | on / off | off | New episodes go to the end of [Up Next](up-next.md) as they arrive. Only episodes that come out after you turn it on; older ones aren't added. |
| **Skip the Intro** | **Off**, 10, 15, 20, 30, 45, 60, 90, 120 s | **Off** | An episode you start from the beginning starts this many seconds in. |
| **Speed** | **As in Settings**, 0.75× to 2× | **As in Settings** | A speed of its own for this show. Otherwise episodes start at the speed in [Settings](settings.md#playback). |

Under **Downloads**:

| Setting | Choices | Default | What it does |
|---|---|---|---|
| **Download New Episodes** | **Off**, **Newest 1**, 3, 5, 10 | **Off** | Keeps the newest unplayed episodes downloaded, by themselves. Whether this waits for Wi-Fi is decided by **Download on Wi-Fi Only** in Settings (not on a Mac, which has no mobile data). |
| **Delete When Played** | on / off | off | A downloaded episode of this show is deleted once you have played it. |
| **Keep at Most** | **No Limit**, 1, 3, 5, 10 **Episodes** | **No Limit** | No more than this many of the show's episodes on the iPhone; the oldest go first. |

On an own.audio server, **Share with the family** decides whether everyone in your family
sees the show and its episodes. It changes on the server at once, so **Cancel** doesn't undo
it. Only whoever followed the show can change it.

### Who can listen

The family's admin chooses who in the family hears a show. For the admin, turning on **Share
with the family** opens **Who Can Listen** instead: the family's members with a switch each,
and **Everyone** and **Nobody** to set them all. **Save** shares the show and lets only the
members switched on listen. On a show already shared, anyone's, **Who Can Listen…** in the
show's **⋯** menu opens the same list. Other admins aren't listed: they can always listen.

Also on an own.audio server, for a show followed by its feed:

- **Save new episodes** stores every new episode on the server as it is published, so it stays
  in your library even if the feed removes it later (a paid feed whose links expire, say).
- **Save Earlier Episodes…** appears when some of the show's earlier episodes aren't on the
  server yet. It says how many and roughly how much room they take, then saves them all or
  just the newest 10. They are fetched from the feed and count towards your family's storage.

Both change on the server at once too, for whoever followed the show or a family admin.

The episode you are listening to is never deleted by these rules. Downloads that a rule starts
by itself are left to iOS to schedule, so they often happen overnight, on Wi-Fi and power.
