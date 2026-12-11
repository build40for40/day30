"""Make Shotlist's halftone cut-outs with OpenAI's image API.

Usage: OPENAI_API_KEY=... python3 brand/imagery/generate.py [name ...]
Writes brand/imagery/<name>.png with a transparent background. Add an object
to OBJECTS, keep PROMPT as it is: the recipe is what keeps the set consistent.
"""
import base64, json, os, sys, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor

MODEL = "gpt-image-2.6-flare"  # gpt-image-2 has no transparent backgrounds
PROMPT = (
    "Black and white halftone print of {object}, like a photograph cut out of an old "
    "paper magazine: a visible coarse dot screen, high contrast, slightly grainy. "
    "The object is cleanly cut out with scissors and keeps a thin, slightly uneven white "
    "paper border around its silhouette. Fully transparent background, no shadow. "
    "Monochrome object only, centred, filling about 70 percent of the frame. "
    "No text, no logos, no people, no hands."
)
OBJECTS = {
    "coffee-cup": "a paper takeaway coffee cup with a plain lid",          # tangerine, day in the life
    "microphone": "a broadcast dynamic podcast microphone on a short boom arm, with no logo or lettering",  # matcha, voice over
    "phone-tripod": "a smartphone standing on a small mini tripod",        # lilac, talking head
    "alarm-clock": "a classic twin-bell alarm clock",                      # lemon, nudges
    "megaphone": "a small handheld megaphone",                             # strawberry, the hook
}

def make(name):
    body = {"model": MODEL, "prompt": PROMPT.format(object=OBJECTS[name]), "size": "1024x1536",
            "quality": "medium", "background": "transparent", "output_format": "png"}
    req = urllib.request.Request("https://api.openai.com/v1/images/generations", json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "Authorization": "Bearer " + os.environ["OPENAI_API_KEY"]})
    try:
        data = json.load(urllib.request.urlopen(req, timeout=300))
    except urllib.error.HTTPError as e:
        return f"{name}: {e.code} {e.read().decode()[:300]}"
    path = os.path.join(os.path.dirname(__file__), name + ".png")
    open(path, "wb").write(base64.b64decode(data["data"][0]["b64_json"]))
    return path

if __name__ == "__main__":
    names = sys.argv[1:] or list(OBJECTS)
    with ThreadPoolExecutor(len(names)) as pool:
        for line in pool.map(make, names):
            print(line)
