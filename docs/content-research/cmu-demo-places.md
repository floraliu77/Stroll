# Draft: two CMU places for the demo

Drafted December 1 for proofreading, in the new locate / question / help format. `cmu-demo-places.json`
has the same text ready to add to `pois` in `stroll-content.json` on `flora/arrival-checkpoints`.
It doesn't fit the format on `main` yet.

## 1. Newell-Simon Hall · History · You're here · `newell-simon-hall`

- **Locate:** You're in Newell-Simon Hall, home to Carnegie Mellon's Human-Computer Interaction Institute and Robotics Institute.
- **Question:** The building is named for Allen Newell and Herbert Simon. In January 1956, Simon told his students what they'd invented over Christmas. What do you think it was?
- **Reveal:** A thinking machine. That's how Simon described their program, the Logic Theorist.
- **Story 1:** They designed it with Cliff Shaw of the RAND Corporation. It could discover proofs for theorems.
- **Story 2:** In 1975, Newell and Simon won the Turing Award for their work in artificial intelligence. Three years later, Simon won the Nobel Prize in Economics.
- **Story 3:** This building was built on top of two older ones that came from the U.S. Bureau of Mines.
- **Alt text:** A tall indoor atrium with a curved skylight, pale brick walls, a green-railed bridge, and tables and plants below.
- **Photo:** `photos/newell-simon-hall.jpg` · [Commons](https://commons.wikimedia.org/wiki/File:Newell_Simon_Hall_atrium.jpg) · Dllu · CC BY-SA 4.0
- **Pin:** 40.443389, -79.94575, radius 40 m (the demo room)
- **Sources:** [1](https://magazine.cs.cmu.edu/ai-trailblazers) · [2](https://www.cs.cmu.edu/link/institutional-memories) · [3](https://en.wikipedia.org/wiki/Newell_Simon_Hall)
- ⚠ **Check:** that the atrium still looks like the photo (2015).

## 2. Gates and Hillman Centers · Architecture · Find it · `gates-hillman-centers`

- **Locate:** Past the Newell Garden, a dark, angular building has scattered windows and upper floors that jut out over slim columns.
- **Question:** It catches about 500,000 gallons of rain and snow every year. What do you think the water is used for?
- **Help:** Keep following the path past the garden. It's the building covered in dark metal.
- **Reveal:** Flushing toilets. The water is kept in a cistern and reused.
- **Story 1:** It opened in 2009 and was designed by Mack Scogin Merrill Elam Architects, of Atlanta. Its walls are covered in zinc.
- **Story 2:** A footbridge joins it to the arts building. It's named for Randy Pausch, the computer science professor known for his Last Lecture.
- **Story 3:** The bridge has penguin cutouts and more than 7,000 LED lights. Pausch gave a First Penguin award to the students who took the biggest risk.
- **Alt text:** A dark, angular building with scattered windows, its upper floors jutting out over slim columns.
- **Photo:** `photos/gates-hillman-centers.jpg` · [Commons](https://commons.wikimedia.org/wiki/File:Carnegie_Mellon_University_Gates_Hillman_Complex_west_side_2.jpg) · Dllu · CC BY-SA 4.0
- **Pin:** 40.443659, -79.944829, radius 25 m (the entrance nearest the garden path)
- **Sources:** [1](https://www.cmu.edu/cdfd/buildings/gates-hillman/index.html) · [2](https://www.architecturalrecord.com/articles/5779-gates-and-hillman-centers) · [3](https://www.cmu.edu/homepage/creativity/2009/fall/lighting-the-way.shtml) · [4](https://www.cmu.edu/randyslecture/bridge.html)
- ⚠ **Check:** that the building looks like the locate line from just past the Newell Garden.
- ⚠ **Check:** that the path is open and the door at its end is the one on the map.

## The demo walk

`cmu-demo-walk.json` is a two-stop set walk, "Newell-Simon to Gates". On a set walk only its own
stops can come up, so Hamburg Hall can't interrupt, and there's no 30-second gap between stops.
The spoken direction after the first stop: "Leave by the main door and turn right, past the Newell
Garden."

![Map of the demo walk](cmu-demo-map.png)

The map and route come from OpenStreetMap (© OpenStreetMap contributors). The Newell Garden and the
front-door pin were checked on Google Maps.

**Simulated with GPS error, 4,000 walks each** (the error sizes are assumptions, not measurements):

| GPS error, indoors / outdoors | Newell-Simon comes up by itself | Gates comes up on the path | Gates too early, before the door |
|---|---|---|---|
| 10 m / 6 m | 100% | 100% | 0% |
| 20 m / 10 m | 100% | 95% | 5% |
| 30 m / 15 m | 96% | 82% | 18% |

Typically Gates buzzes about 52 m past the door, with the garden behind you and about 26 m to go.
The simulation assumes every reading passes the app's 30 m accuracy limit. Indoors, some won't.

## Run of show

1. Developer tools → **Real location**, before starting.
2. **Walks** tab → Newell-Simon to Gates → **Start walk**, in the room.
3. If nothing comes up in about 20 seconds: Developer tools → bring up Newell-Simon Hall.
4. After Newell-Simon's story, the walk moves on by itself **15 seconds** later if nobody taps (added
   on `flora/arrival-checkpoints` in 4a39678). To keep talking in the room, tap **Pause** before the
   story ends. Tap **Resume** as you head out, then **Continue walk** when it shows. That gives a
   drifting indoor reading less time to bring up Gates early.
5. At the Gates checkpoint, tap **Found it**. With no tap, the guide gives up after about 40 seconds.

**Fallback:** the same walk in Demo walk mode. The first stop comes up after 10 seconds and the
second 10 seconds after Continue walk (or after it moves on by itself). Pause stops the countdown.

## Adding them to the app

1. Add both entries from `cmu-demo-places.json` to `pois` on `flora/arrival-checkpoints`, and both
   photos to the asset catalog.
2. Add `cmu-demo-walk.json` to `walks`. `demoWalk.order` doesn't change.
3. Generate the 14 Sky clips (13 place lines and 1 direction) with `Tools/voice/generate.py`. Until
   then the iPhone voice reads them.
4. Run `Tools/check-walk-model.sh`, raise the build number and upload to TestFlight.
