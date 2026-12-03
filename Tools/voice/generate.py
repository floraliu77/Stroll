"""Generate narration clips with Kokoro (free, Apache 2.0) for lines that have no recording yet.

Lines with "audio": null in Shared/Content/stroll-content.json (place lines, walk directions and
app lines like "Walk complete…") are read by the iPhone voice as a placeholder. This script turns them into clips: Kokoro voice -> .m4a in Resources/Audio/, then points
the line at the new clip. Places whose lines all get clips lose their "audioStatus" placeholder mark
and get "audioVoice" so we know which voice made them. Lines that already have a recording are never
touched.

Setup (once, from the Stroll folder; see docs/content-drafts/README.md):
    python3 -m uv venv --python 3.12 Tools/voice/.venv
    python3 -m uv pip install --python Tools/voice/.venv "onnxruntime==1.23.2" kokoro-onnx
    # plus kokoro-v1.0.onnx and voices-v1.0.bin in Tools/voice/models/

Use:
    Tools/voice/.venv/bin/python Tools/voice/generate.py --list              # what would be generated
    Tools/voice/.venv/bin/python Tools/voice/generate.py --sample heinz-chapel  # one test clip, no changes
    Tools/voice/.venv/bin/python Tools/voice/generate.py                      # generate everything missing
    Tools/voice/.venv/bin/python Tools/voice/generate.py --redo st-paul-cathedral-story1   # regenerate clips
    Tools/voice/.venv/bin/python Tools/voice/generate.py --redo-years         # regenerate lines with years
Options: --voice af_sky (default), --speed 1.0 (default).

Years are read the way people say them ("1906" -> "nineteen oh six"); only the spoken text changes,
the app still shows "1906". --redo only touches clips this tool made (places with "audioVoice"), never
recordings made another way.
"""

import argparse
import json
import re
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np
from kokoro_onnx import Kokoro

ROOT = Path(__file__).resolve().parents[2]
CONTENT = ROOT / "Shared/Content/stroll-content.json"
AUDIO = ROOT / "Resources/Audio"
MODELS = ROOT / "Tools/voice/models"
SAMPLES = ROOT / "Tools/voice/samples"

ONES = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
        "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
TENS = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
# A 4-digit number from 1000 to 2099 that isn't part of a bigger number like 97,000.
YEAR = re.compile(r"(?<![\d,])(1\d{3}|20\d{2})(?!\d|,\d{3})")


def two_digits(n):
    if n < 20:
        return ONES[n]
    return TENS[n // 10] + ("" if n % 10 == 0 else "-" + ONES[n % 10])


def year_words(year):
    """1906 -> nineteen oh six, 1910 -> nineteen ten, 1900 -> nineteen hundred,
    2002 -> two thousand two, 2023 -> twenty twenty-three."""
    high, low = divmod(year, 100)
    if 2000 <= year <= 2009:
        return "two thousand" + ("" if low == 0 else " " + ONES[low])
    if year % 1000 == 0:
        return ONES[year // 1000] + " thousand"
    if low == 0:
        return two_digits(high) + " hundred"
    return two_digits(high) + " " + ("oh " + ONES[low] if low < 10 else two_digits(low))


# "the 1930s" -> "the nineteen thirties", "the 1900s" -> "the nineteen hundreds".
DECADE = re.compile(r"(?<![\d,])(1\d{3}|20\d{2})s\b")


def decade_words(year):
    words = year_words(year)
    return words[:-1] + "ies" if words.endswith("y") else words + "s"


# Initials in names ("Y. A. Tittle", "H. J. Heinz", "John P. Bindley"): Kokoro takes each full
# stop as the end of a sentence and pauses, so the name falls apart. Read them as letters with no
# stops. A alone reads as "uh", so it's written "Eigh" (said like the letter).
INITIALS = re.compile(r"\b((?:[A-Z]\.\s?){1,3})(?=[A-Z][a-z])")
LETTER = {"A": "Eigh", "I": "Eye"}


def say_initials(match):
    letters = re.findall(r"[A-Z]", match.group(1))
    return " ".join(LETTER.get(c, c) for c in letters) + " "


# Names Sky says wrong, spelled the way they should sound (picked by ear, Nov 20, 2026). Longest
# first, so the full name wins over its parts.
SAY_AS = [
    ("José de Jesús Vallejo", "Ho-say day Hay-soos Vah-yay-ho"),
    ("Vallejo", "Vah-yay-ho"),
    ("Clouch", "Clowch"),   # rhymes with couch
    ("Alameda", "Al-uh-may-duh"),   # /aləˈmādə/
]


# A sentence of one to three words at the start of a longer line, e.g. "Just one."
SHORT_ANSWER = re.compile(r"^((?:\S+\s){0,2}\S+[.!?])\s+(?=\S)")
SHORT_ANSWER_PAUSE = 0.7   # seconds after it; a little longer than Kokoro's own sentence gap


def spoken(text):
    """The text as Sky should say it. Only the audio uses this; the app shows the original."""
    for written, said in SAY_AS:
        text = text.replace(written, said)
    text = INITIALS.sub(say_initials, text)
    text = re.sub(r"\bU\.\s?S\.", "U S", text)        # "U.S." without two full stops
    text = re.sub(r"\bSt\. (?=[A-Z])", "Saint ", text)   # "St. Paul" is Saint Paul, not "sint."
    text = DECADE.sub(lambda m: decade_words(int(m.group(1))), text)   # before YEAR, which would leave "thirtys"
    return YEAR.sub(lambda m: year_words(int(m.group(1))), text)


def all_lines(poi):
    lines = [("locate", poi["locate"]), ("question", poi["question"])]
    if poi.get("findHelp"):
        lines.append(("help", poi["findHelp"]))
    lines.append(("reveal", poi["reveal"]))
    lines += [(f"story{n}", line) for n, line in enumerate(poi["story"], start=1)]
    return [(kind, line, f"{poi['id']}-{kind}") for kind, line in lines]


def missing_lines(content):
    """(place, line dict, clip name) for every line without a recording, in content order."""
    for poi in content["pois"]:
        for kind, line, clip in all_lines(poi):
            if not line.get("audio"):
                yield poi, line, clip


def missing_other_lines(content, voice):
    """(line dict, clip name) for walk directions and app lines ("Walk complete…") without a
    recording. Walk directions become e.g. oakland-cue1-sky; app lines e.g. done-sky. The voice is
    in the name so a new clip never clashes with an older recording of the same line."""
    tag = voice.split("_")[-1]
    for walk in content.get("walks", []):
        for n, stop in enumerate(walk["stops"], start=1):
            cue = stop.get("cue")
            if cue and not cue.get("audio"):
                yield cue, f"{walk['id']}-cue{n}-{tag}"
    for name, line in content.get("lines", {}).items():
        if not line.get("audio"):
            yield line, f"{name}-{tag}"


def to_m4a(samples, rate, out_path):
    """Write Kokoro's samples as a mono AAC .m4a with the Mac's built-in afconvert."""
    pcm = (np.clip(samples, -1.0, 1.0) * 32767).astype(np.int16)
    with tempfile.TemporaryDirectory() as tmp:
        wav_path = Path(tmp) / "line.wav"
        with wave.open(str(wav_path), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(rate)
            w.writeframes(pcm.tobytes())
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "64000", str(wav_path), str(out_path)],
                       check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--list", action="store_true", help="only list the lines that would be generated")
    parser.add_argument("--sample", metavar="PLACE_ID", help="generate that place's question into "
                        "Tools/voice/samples/ without changing anything else")
    parser.add_argument("--redo", nargs="+", metavar="CLIP", help="regenerate these clips (only ones "
                        "this tool made)")
    parser.add_argument("--redo-years", action="store_true", help="regenerate this tool's clips whose "
                        "text has a year")
    parser.add_argument("--voice", default="af_sky")
    parser.add_argument("--speed", type=float, default=1.0)
    args = parser.parse_args()

    content = json.loads(CONTENT.read_text())
    todo = list(missing_lines(content))

    if args.list:
        others = list(missing_other_lines(content, args.voice))
        print(f"{len(todo) + len(others)} lines without a recording:")
        for poi, line, clip in todo:
            print(f"  {clip}: {spoken(line['text'])}")
        for line, clip in others:
            print(f"  {clip}: {spoken(line['text'])}")
        return

    if args.redo or args.redo_years:
        made_here = [(poi, line, clip) for poi in content["pois"] if poi.get("audioVoice")
                     for _, line, clip in all_lines(poi)]
        if args.redo:
            known = {clip for _, _, clip in made_here}
            unknown = [c for c in args.redo if c not in known]
            if unknown:
                sys.exit(f"Not clips this tool made (left alone): {', '.join(unknown)}")
            todo = [t for t in made_here if t[2] in args.redo]
        else:
            todo = [t for t in made_here if YEAR.search(t[1]["text"])]

    kokoro = Kokoro(str(MODELS / "kokoro-v1.0.onnx"), str(MODELS / "voices-v1.0.bin"))

    def say(text):
        return kokoro.create(spoken(text), voice=args.voice, speed=args.speed, lang="en-us")

    def speak(text, out_path):
        # A short answer up front ("Just one. Each column…") read in one go ends on a rising,
        # question-like pitch. Said on its own it falls like a statement, so it's recorded
        # separately with a slightly longer pause before the rest.
        short = SHORT_ANSWER.match(text)
        if short:
            first, rate = say(short.group(1))
            rest, _ = say(text[short.end():])
            loud = np.flatnonzero(np.abs(first) > 0.01)
            first = first[: loud[-1] + 1] if len(loud) else first
            samples = np.concatenate([first, np.zeros(int(SHORT_ANSWER_PAUSE * rate), dtype=first.dtype), rest])
        else:
            samples, rate = say(text)
        to_m4a(samples, rate, out_path)

    if args.sample:
        poi = next((p for p in content["pois"] if p["id"] == args.sample), None)
        if poi is None:
            sys.exit(f"No place with id '{args.sample}'")
        SAMPLES.mkdir(parents=True, exist_ok=True)
        out = SAMPLES / f"{args.sample}-locate-{args.voice}.m4a"
        speak(poi["locate"]["text"], out)
        print(f"Sample: {out}\nText: {poi['locate']['text']}")
        return

    # Per-place "Alright, got it. Moving on." lines without audio share one clip per voice (e.g. skip-sky).
    skip_places = [poi for poi in content["pois"] if poi.get("skipLine") and not poi["skipLine"].get("audio")]
    others = list(missing_other_lines(content, args.voice))
    if not todo and not skip_places and not others:
        print("Nothing to generate.")
        return
    if skip_places:
        clip = "skip-" + args.voice.split("_")[-1]
        print(f"[skip] {clip}: {spoken(skip_places[0]['skipLine']['text'])} ({len(skip_places)} places)")
        speak(skip_places[0]["skipLine"]["text"], AUDIO / f"{clip}.m4a")
        for poi in skip_places:
            poi["skipLine"]["audio"] = clip
    for n, (poi, line, clip) in enumerate(todo, start=1):
        print(f"[{n}/{len(todo)}] {clip}: {spoken(line['text'])}")
        speak(line["text"], AUDIO / f"{clip}.m4a")
        line["audio"] = clip
    for n, (line, clip) in enumerate(others, start=1):
        print(f"[walk/app {n}/{len(others)}] {clip}: {spoken(line['text'])}")
        if not (AUDIO / f"{clip}.m4a").exists():   # e.g. skip-sky is shared with the places
            speak(line["text"], AUDIO / f"{clip}.m4a")
        line["audio"] = clip

    voice_note = f"kokoro {args.voice} (generated, speed {args.speed}); final voice not decided yet"
    for poi in content["pois"]:
        if "audioStatus" in poi and not any(p is poi for p, _, _ in missing_lines(content)):
            del poi["audioStatus"]
            poi["audioVoice"] = voice_note
    CONTENT.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n")
    print(f"Done: {len(todo) + len(others) + (1 if skip_places else 0)} clips in Resources/Audio/. "
          "Run Tools/check-walk-model.sh next.")


if __name__ == "__main__":
    main()
