# Apple Watch

Marionette on Apple Watch is a trackpad for the session on the iPhone. It connects to no computer
itself: what the finger does goes to Marionette on the iPhone, which puts it into the session the same
way as input from a mouse. Nothing is installed on the computer.

It runs on watchOS 10 or later, which every Apple Watch from Series 4 and the first SE has.

## Using it

Open Marionette on the Watch while a session is open on the iPhone. The whole display is the trackpad.

| On the Watch | In the session |
|---|---|
| Slide | Moves the pointer |
| Tap, double tap | Click, double click |
| Tap in the marked corner | Secondary click |
| Hold until the Watch taps back, then slide | Drag, until the finger lifts |
| Turn the Digital Crown | Scroll |
| The button in the top corner, with Wrist Control on | Starts and stops moving the pointer with the wrist |

The line at the bottom edge is short and grey when the trackpad is ready, and long and coloured during
a drag. Without a session to control, the Watch says why in place of the trackpad.

A finger, a keyboard and a mouse on the iPhone go on working. They share one pointer with the Watch:
a button held on the Watch stays held while one of them moves the pointer.

## Settings

All settings are on the iPhone, in Settings › Apple Watch, and reach the Watch as they are changed.

| Setting | Default | |
|---|---|---|
| Use as Trackpad | on | |
| Pointer Speed | 100 % | 50 to 300 % |
| Pointer Acceleration | on | off, the pointer goes twice as far as the finger at any speed |
| Tap to Click | on | |
| Secondary Click | Bottom Right Corner | Bottom Left Corner, Touch and Hold, Off |
| Drag Delay | 0.5 s | 0.2 to 1 s |
| Scrolling Speed | 100 % | 50 to 300 % |
| Natural Scrolling | on | |
| Haptics | on | |
| Wrist Control | off | Air Mouse: the pointer follows the wrist as it turns. Tilt: the pointer moves for as long as the wrist is tilted. |

With Touch and Hold, a finger that rests and lifts is the secondary click, and one that rests and
slides drags.

A finger on the display keeps the wrist from moving the pointer, and so does typing on a hardware
keyboard.

## Installing it

The Watch app is part of the iPhone app and is installed with it. The iPhone puts it on the paired
Watch by itself if Automatic App Install is on in its Watch app (General); otherwise install it from
the list at the end of that app's My Watch page.

To install a build of your own:

1. Turn on Developer Mode on both devices, in Settings › Privacy & Security. It appears there once the
   device has been connected to Xcode; the Watch connects through its iPhone.
2. `llc.turing.Marionette` belongs to Turing Software's team, so signing with another team takes a
   bundle identifier of your own. The Watch app's is the same with `.watchkitapp` after it.
   ```
   Scripts/env.sh set MARIONETTE_DEVELOPMENT_TEAM <team id>
   Scripts/env.sh set MARIONETTE_BUNDLE_ID <your.identifier>
   Scripts/env.sh set MARIONETTE_DEVICE --connected
   ```
3. Have Xcode register the Watch with the team and build its app, once. Xcode › Settings › Accounts has
   to be signed in to the team, and `xcodebuild -showdestinations -scheme MarionetteWatch` gives the
   Watch's identifier:
   ```
   xcodebuild build -project Marionette.xcodeproj -scheme MarionetteWatch -destination 'id=<watch id>' \
       -derivedDataPath DerivedData-device -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
       CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=<team id> MARIONETTE_BUNDLE_ID=<your.identifier>
   ```
4. Build both, install them on the iPhone and launch:
   ```
   .agents/skills/run-app/scripts/install-on-device.sh
   ```

An app with another identifier is another app: it stands beside the App Store's and has a library of
its own. A build signed with a free account stops opening after seven days.

To run the Watch app from Xcode, with its debugger, choose the MarionetteWatch scheme and the Watch.

## How it works

| Where | What it does |
|---|---|
| `Packages/WatchLink` | What both apps share, without I/O: the settings, the messages, the gesture state machine (`TrackpadGesture`), wrist movement (`WristPointer`) and the pacing of messages (`InputOutbox`). |
| `App/MarionetteWatch` | The Watch app: `TrackpadView`, `Trackpad` (gestures, crown, wrist, haptics) and `PhoneLink` (the connection). |
| `App/Marionette/Platform/WatchConnection.swift` | The iPhone's end of the connection. |
| `WatchTrackpad` in `Packages/MarionetteKit` | Keeps the settings, tells the Watch whether there is something to control, and passes its input to the `SessionModel`. |

`SessionModel` has a `PointerInterpreter` for the Watch beside the one for a mouse, so clicks, drags, scrolling,
the monitor's display and the edges of a zoomed picture behave as they do for a mouse.

**Input goes as messages that are answered.** WatchConnectivity queues whatever it is given, and how
fast it delivers varies with the devices and the radio. `InputOutbox` has at most three batches on
their way. Movement made meanwhile adds up into one step, so a slow connection gives a coarser
pointer rather than one that trails behind, while presses and releases keep their place and are never
merged. The Watch logs how long the answers take, in the category `WatchLink`.

**A button cannot stay down.** The iPhone lets go of what the Watch holds when

- the Watch says so, which it also does as its app leaves the front;
- a batch is missing, since it may have held the release;
- the Watch goes out of reach, or says nothing for 2 s (it repeats every 0.4 s that it holds a button);
- the session ends, reconnects or stops taking input, or Marionette leaves the front.

Input that is held up for 2 s is dropped, on the Watch or as it arrives: a click that comes late lands
somewhere else.

**The state goes both ways it can.** The iPhone sends its status and the settings as a message, for a
Watch that is listening, and as the application context, which waits for one that is not. The Watch also
asks whenever it comes to the front or into reach.

## Limits

- **Marionette has to be in front on the iPhone**, as for any session.
- **The Watch app works while it is in front.** watchOS suspends it when the wrist goes down, and
  returns to the clock after a while. Settings › General › Return to Clock on the Watch sets how long,
  for each app, up to an hour.
- **One finger.** watchOS reports a single touch to apps, so there is no scrolling or secondary click
  with two fingers.
- **Edges and buttons belong to watchOS.** The side button, pressing the crown and covering the
  display do what they always do.
- **No pinch to click.** watchOS gives apps its double tap gesture only from watchOS 11, on Series 9,
  Ultra 2 and later, and only as a press of one button on the display.
- **Wrist control uses more power**: it keeps the motion sensors running, only while it is started.
