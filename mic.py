# Claude Deck mic: turns one recorded WAV into text with faster-whisper, on
# this PC (no internet, no key). Prints {"text": ..., "lang": ...} as JSON.
# Usage: python mic.py <wav> [tiny|base|small]
import json
import sys


def main():
    wav = sys.argv[1]
    model = sys.argv[2] if len(sys.argv) > 2 else "small"
    if model not in ("tiny", "base", "small"):
        model = "small"
    from faster_whisper import WhisperModel

    m = WhisperModel(model, device="cpu", compute_type="int8")
    # Always Tagalog (user, 2026-12-09: "Pinoy ako"): auto-detect heard Taglish as Indonesian.
    # The prompt is a Taglish sample, so English words stay English instead of being "Tagalogized".
    tl = dict(language="tl", initial_prompt="Bro, ayusin mo yung Claude deck, tapos i-test mo sa phone ko. Okay, sige.")
    try:
        segs, info = m.transcribe(wav, beam_size=1, vad_filter=True, **tl)
        segs = list(segs)
    except Exception:
        segs, info = m.transcribe(wav, beam_size=1, **tl)
        segs = list(segs)
    text = " ".join(s.text.strip() for s in segs).strip()
    sys.stdout.write(json.dumps({"text": text, "lang": info.language}))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.stdout.write(json.dumps({"error": str(e)[:300]}))
        sys.exit(1)
