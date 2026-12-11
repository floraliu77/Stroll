# Stroll (beta)

Stroll helps you discover the interesting things you walk past every day, like hidden
history, public art, surprising architecture and natural history. You put your phone in your
pocket and walk. When you get near a point of interest, Stroll taps your wrist or buzzes your
phone, gives you a clue and a question, and then tells you the story behind it. You can
listen with headphones or read along, and everything you explore is saved in your Journal.

We're currently testing version 0.1 (build 9) on TestFlight. It has 58 places across North
Oakland and Squirrel Hill in Pittsburgh and Niles in Fremont, CA, plus 3 set walks.

## What you need

You'll need an iPhone with iOS 17 or later. We recommend headphones, but if you don't have
them, you can read each place as text or play it through your phone's speaker.

An Apple Watch with watchOS 10 or later is optional. If you have one, it taps your wrist when
you're near a place, and you can answer from the watch without taking out your phone. If you
don't, your phone buzzes instead.

## Download

### On your iPhone

1. Open the TestFlight invitation on your iPhone, from the email or the link we sent you. If
   you don't have the TestFlight app yet, the invitation takes you to the App Store to get it.
2. In TestFlight, tap **Install** next to **Stroll Walks**.
3. Open Stroll.

TestFlight link: https://testflight.apple.com/join/DdJc9MAE

### On your Apple Watch (optional)

You don't need to download anything extra, because the watch app comes with the iPhone app.
If your watch installs apps automatically, Stroll will appear on it a few minutes after you
install it on your iPhone. If it doesn't, open the **Watch** app on your iPhone, go to
**My Watch**, scroll down to **Available Apps**, and tap **Install** next to Stroll.

Once it's installed, open Stroll on your watch while your iPhone is nearby, so the two can
connect.

## The first time you open Stroll

A short setup explains how Stroll works and asks for three permissions. You can skip any of
them with **Not now** and turn them on later in your iPhone's Settings.

- We ask for your **location** so Stroll knows when you're near a place, even with your phone
  locked in your pocket. Stroll only uses it while you're exploring.
- We ask to send **notifications** so we can tell you about a place when Stroll isn't on screen.
- If you have an Apple Watch, we ask for **Health** access. Stroll runs a walking session on
  your watch so it can keep tapping your wrist while your arm is down. We don't save anything to Health.

## Two ways to walk

You can **explore freely**: tap **Start Exploring** on the map, put your phone away and
wander. Any place can come up, in any order.

Or you can **take a set walk**: open the **Walks** tab, pick a walk and tap **Start walk**.
Stroll guides you from stop to stop in order, with spoken directions in between.

| Walk | Stops |
|---|---|
| Oakland | 4 |
| Steeples and Spires | 4 |
| Newell-Simon to Gates | 2 |

## What happens at each place

1. When you feel a tap on your wrist or a buzz from your phone, a place is nearby. Its photo
   and first line appear on your phone and watch.
2. Stroll gives you a clue about where to go and what you're walking toward. If you're stuck,
   tap **Help me find it** for an extra hint.
3. When you get there, tap **Found it**. Stroll then asks you a question, such as "How many
   pieces of stone do you think make up one column?"
4. Tap **Tell me more** to hear the answer and the story, or **Skip** to move on. If you skip,
   the place is saved in your Journal as skipped and comes up again on your next walk.
5. When you're done, tap **Keep exploring** (or **Continue walk**). If you don't tap
   anything, Stroll moves on by itself after a little while.

While a place is playing, you can pause with the large round button in the middle. It turns
green while you're paused, so you know where to tap to carry on. The **↺** button next to it
replays the place from the start. At the top, you can switch between **Listen** and **Read**,
and change the speed to 0.75×, 1× or 1.25×. If you switch to Listen without headphones,
Stroll asks first, so nothing plays out loud by surprise. You can also slide the sheet down to
see the map while you keep listening.

Your **Journal** keeps every place you explored or skipped, grouped by day. Open a card to see
its photo, clue, question and story, or tap **Listen again** to hear it once more.

## Trying it anywhere, or walking for real

The beta opens in **Demo walk**, so you can try Stroll from anywhere, even at your desk or
outside Pittsburgh. Places come up on a timer, about one every 10 seconds, wherever you are.

To use your real location, tap the settings button at the top right of the map, then
**Developer tools**, then **Real location**. Start exploring and walk toward the places on the
map. A place comes up when you're within about 30 m of it.

Developer tools also lets you restart a walk, see the photo credits, and bring up any place
straight away.

## Accessibility

- Stroll works with VoiceOver, and the guide and VoiceOver won't talk over each other.
- Read mode shows every place as text, with no sound.
- Text grows with Larger Text (Settings → Accessibility → Display & Text Size).
- The category colours pass WCAG AA contrast and stay distinct for people with colour
  blindness.
- Every photo has a text description.

## Sending us feedback

Take a screenshot while you're using Stroll, and TestFlight will offer to send it to us. You
can also open TestFlight and tap **Send Beta Feedback**. We'd love to hear what felt clear,
confusing or fun.

## Known issues

- Newer AirPods sometimes show as not connected when you start, even when they are. If that
  happens, tap **Play out loud** and the guide will play through your AirPods anyway. We're
  fixing this in the next build.
- We haven't checked 10 of the 58 place locations on site yet, so with Real location, a place
  may come up a few metres early or late.

## What's real and what's simulated

| | |
|---|---|
| Location | Real when you turn on Real location. In the Demo walk (the default), we simulate it. |
| Apple Watch | Real. It taps your wrist and mirrors your phone, and a tap on either one updates both. |
| Audio | Real recorded clips. If you're listening to music, it pauses during a place and picks up again afterwards. |
| Voice | AI-generated. We made every clip with [Kokoro](https://github.com/hexgrad/kokoro)'s Sky voice, for free on our own Mac. |
| Places | We researched them using Wikidata, OpenStreetMap and Wikimedia Commons. |
| Photos | Real photos from Wikimedia Commons, credited in the app. |

## For the team

You'll find the build steps, tools and how we work in Git in
[the main README](README.md#for-the-team).

## Credits

- Team Green: Flora Liu, Mara Harris, Makaela Jarngin
- Photos are by Wikimedia Commons contributors, under CC0, CC BY and CC BY-SA licenses. The
  full list is in the app under Photo credits.
- The voice is [Kokoro](https://github.com/hexgrad/kokoro) (Apache 2.0), Sky voice.
- We cross-checked our place research against OpenStreetMap, Wikidata and Google Maps.
- Built with help from Claude Code.
