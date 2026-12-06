---
title: Getting started
nav_order: 2
description: "Until you follow a show or add a server, the app opens on a welcome screen: an own.audio account at the top, and three ways in that need no account."
---

# Getting started

## The first screen

Until you follow a show or add a server, the app opens on a welcome screen.

![The welcome screen](images/8-welcome.jpg){: width="300"}

At the top, **Use own.audio**: an own.audio account keeps your shows, and where you are in
them, on every device.

- **Create an own.audio Account** opens a sheet with **Continue with Apple** and **Continue
  with Google** at the top: either makes the account on first use. Or fill in **Your Name**,
  **Email** and a **Password** of at least 12 characters (a few words are fine), then **Create
  Account**. The app signs in to the new account straight away. own.audio emails you a link to
  confirm the address.
- **Sign In** opens the same sheet for an account you already have: Apple, Google, or your
  **Email** and **Password**.
- **Try the Demo Library** signs in to a shared own.audio server with sample shows, with no
  account needed.

Both sheets show **Server: own.audio** and can't be pointed anywhere else; for another
own.audio server, use **Add a Server**.

Under **Or listen without an account**:

- **Find a Show** opens [Discover](discover.md): browse categories or search by name.
- **Add a Feed by Address** follows a show by its RSS feed address.
- **Import from Another App** brings over every show from another podcast app at once; see
  [Move your shows from another app](#move-your-shows-from-another-app).
- **Add a Server** adds an own.audio, Audiobookshelf or gPodder sync account.

None of them is required before the others. Most people start with **Find a Show**.

Once something is there, the app opens on its four tabs: **New Episodes**, **Shows**,
**Downloads** and **Discover** (the magnifying glass).

## Follow a show by searching

1. Tap **Find a Show** (or the **Discover** tab later on).
2. Type the show's name in the search field, **Shows and Episodes**.
3. Tap the show in the results, then tap **Follow**.

After following, the button changes to **Following — Open the Show**. The show's newest
episodes appear in New Episodes from then on.

## Follow a show by its feed address

Every podcast publishes an RSS feed. If you have its address (often a link called "RSS" on the
show's website):

1. Tap **Add a Feed by Address** on the welcome screen, **Add by Address** at the top of
   Discover, or **+** (**Add a Show**) on the Shows tab.
2. Paste the address under **Feed Address**, for example `https://example.com/feed.xml`.
3. Tap **Follow**.

You can leave out `https://`; the app adds it. Addresses that start with `feed://`,
`podcast://` or `pcast://` work too.

### Links from web pages and other apps

When you tap a `feed://` or `podcast://` link in Safari or another app, own.podcast opens with
**Add a Show** already filled in. Check the address and tap **Follow**.

### Where the show is followed

With no server, every show is followed on **This Device**. If you have added a server that
takes new shows (an Audiobookshelf account that may upload), a **Follow On** picker appears, so
you can choose between this device and that server. See [Servers and sync](servers.md).

## Move your shows from another app

Most podcast apps can export the shows you follow as an **OPML** file, usually somewhere in
their settings. own.podcast reads it and follows the same shows. Apple Podcasts has no export
of its own; see [From Apple Podcasts](#from-apple-podcasts) below.

1. Export the OPML file from the other app and save it to Files, or send it to this device.
2. Open it in one of these ways:
   - **Import from Another App** on the welcome screen, in **Add a Show** (the **+** on the
     Shows tab), or in **Settings → Other Podcast Apps**, then pick the file.
   - Tap the file in the Files app, or in Mail or Messages, and choose own.podcast from the
     share sheet. Files ending in `.opml` and `.xml` both work.
3. **Import Shows** lists every show in the file with its feed address. All are ticked except
   the ones you already follow there, which say **Following**. Tap a show to leave it out, or
   use **Select All** / **Select None**.
4. With a server that takes new shows, **Follow On** picks where they go, as in Add a Show.
5. Tap **Add**. The app follows the shows a few at a time, each by its feed, and shows how far
   it is. A show that can't be added doesn't stop the others.

At the end you see what was **Added**, what you were **Already Following** (including two
lines of the file that turn out to be the same show), and what **Couldn't Add**, with the
reason: **Not a podcast feed**, **The feed can't be reached**, or the server's answer. A feed
that has moved or closed can't be followed from the file; look the show up in
[Discover](discover.md) instead.

Positions and played episodes don't come along: an OPML file lists only the shows.

To take your shows to another app, use **Export Shows** in
[Settings](settings.md#other-podcast-apps).

### From Apple Podcasts

Apple Podcasts can't save an OPML file, on the iPhone or on the Mac. On a Mac the list of your
shows is still there, in Apple Podcasts' own library file, and one command in Terminal turns it
into OPML. The Mac's Podcasts library is the same one your iPhone has when both use the same
Apple Account.

1. Open **Terminal** (Applications → Utilities).
2. Paste this as one line and press Return:

   ```sh
   sqlite3 ~/Library/Group\ Containers/243LU875E5.groups.com.apple.podcasts/Documents/MTLibrary.sqlite "select '<?xml version=\"1.0\" encoding=\"UTF-8\"?><opml version=\"2.0\"><head><title>Apple Podcasts</title></head><body>' || group_concat('<outline type=\"rss\" text=\"' || replace(replace(replace(coalesce(ZTITLE, ''), '&', '&amp;'), '<', '&lt;'), '\"', '&quot;') || '\" xmlUrl=\"' || replace(ZFEEDURL, '&', '&amp;') || '\"/>', '') || '</body></opml>' from ZMTPODCAST where ZFEEDURL is not null" > ~/Desktop/apple-podcasts.opml
   ```

   It only reads the library; Apple Podcasts is not changed.
3. If Terminal says **Operation not permitted**, macOS is protecting the other app's files:
   allow Terminal in **System Settings → Privacy & Security → Full Disk Access**, then run the
   line again. You can turn it off afterwards.
4. **apple-podcasts.opml** is now on your Desktop. AirDrop it to your iPhone or iPad, or save it
   to iCloud Drive, and open it in own.podcast as described above.

The file can also list shows you once played but no longer follow. Untick them in **Import
Shows**.

Without a Mac, follow the shows one by one with [Find a Show](#follow-a-show-by-searching).

## Add a server

You only need this if you run a server or have an account on one.

1. Tap **Add a Server** on the welcome screen, or **Settings → Add a Server** later.
2. Leave **Kind** on **Automatic**, or pick **own.audio**, **Audiobookshelf** or
   **gPodder sync**. With **Automatic** the app finds out which one answers at the address.
3. Type the server's address, your **Email** or **User Name**, and your **Password**.
4. Tap **Add**.

For own.audio's hosted service, set **Kind** to **own.audio** and type just `own.audio` as
the address. A home server's address can be typed without `https://`; the app tries HTTPS
first and then plain HTTP. If the own.audio
server accepts them, **Continue with Apple** and **Continue with Google** buttons appear under the
form; use the account you use on that server. If your account has two-factor sign-in, the form
asks for the **Two-Factor Code** from your authenticator app, then **Verify**.

[Servers and sync](servers.md) explains what each kind of server adds.

## Try the public demo

To see what a server adds without an account, tap **Try the Demo Library** on the welcome
screen. It signs in to a shared own.audio server with sample shows. You can
remove it again in [Settings](settings.md) at any time.
