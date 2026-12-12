# Productium

<img src="assets/screens.png" alt="today, schedule and review" width="840">

an iPhone app that keeps track of your day and plans your homework around it!

you tell it what's going on in plain words, like "chem lab report due thursday, about 2 hours" or "i was at the
library from 3 to 4", and it sorts out the rest. it knows your school timetable, so most of the day fills itself in,
and you only answer the parts it can't guess.

it features:
- one box for everything: tasks, due dates, what you did, how you feel. simple lines like "start reading",
  "8:57-9:30 asic" or "done essay" are instant and work offline
- buttons to start and stop whatever you're doing, from the app, the lock screen or control center
- a daily budget instead of a timetable for homework: what's left of each task is spread evenly over the days before
  it's due, and each day gets a number of minutes and a queue in the order to take them. do them in any order, at any
  time; if a day goes badly the rest is spread over the days left instead of piling onto tomorrow
- tasks with no deadline or no estimate work too: they wait under "when you're ahead" until the required work is fine
- gaps in your day that you can label in one tap, split into pieces, or leave unlabelled
- close the day in the evening, and a streak of closed days
- levels made of hours: every goal (a course, a project, painting) levels up from the time you put into it
- wake up alarms set from when your first class starts
- one review page: are you on pace, where the time went (each course on its own row), and what it learned about
  your week, each with one change you can apply
- a group with friends: see each other's day, budget and levels, nudge someone with a message, and pick a task for
  each other (only your day's blocks, your progress and a name are shared)
- three notifications a day at most by default: morning, free now, and close the day
- sleep and steps from Apple Health, and where you were from location
- an optional pause before opening scrolling apps

# Install

it's free, but it isn't on the App Store, so you install it with a free Apple ID through
[SideStore](https://sidestore.io):

1. set up SideStore on your iPhone (follow their guide)
2. in SideStore, go to **Sources**, tap **+** and add
   `https://github.com/darshg321/productium/releases/latest/download/source.json`
3. find **Productium** and tap **Get**
4. on the phone, go to Settings → General → VPN & Device Management and trust your Apple ID

SideStore refreshes the app every 7 days so it keeps opening. updates show up in SideStore too.

you can also install it from a computer with [Impactor](https://github.com/claration/Impactor): download
`Productium-free.ipa` from the [latest release](https://github.com/darshg321/productium/releases/latest) and open it in
Impactor with the phone plugged in.

on Linux, one command does all of that. run:

```sh
curl -fsSL https://raw.githubusercontent.com/darshg321/productium/main/scripts/install.sh | bash
```

it installs what it needs (flatpak, usbmuxd and Impactor), asks for your Apple ID the first time, then downloads the
latest release and puts it on the phone, over USB or Wi-Fi (Wi-Fi works once the phone has had one USB install from
that computer, with both on the same network). run it again to update, or within 7 days to keep the app opening. add
`bash -s -- --dev` instead of `bash` at the end to get the latest dev build.

### The AI part

the box uses Claude through a small server of mine that runs on a Raspberry Pi over Tailscale. without it the app
still works: start buttons, the plan, levels, alarms and reviews all run on the phone, and lines that name something
you already have ("start reading", "asic 10 min ago", "past 30 min shower", "done essay", "mood 4") never need it. if you have your own server, put its address and key in Settings → Claude.

# Building

there's no Mac involved. the planning code is a Swift package that builds and tests on Linux, and GitHub Actions builds
the app:

```sh
cd Packages/ProductiumCore && swift test
```

every push to `main` makes a new release with the `.ipa`. pushes to `dev` make a separate **Productium Dev** app that
installs next to the normal one with its own data, for testing. more detail is in [DESIGN.md](DESIGN.md).

### Contact
email me at darshg321 (@) gmail.com :)
