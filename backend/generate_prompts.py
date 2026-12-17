"""Synthesize new or changed TOVA prompts once using the same configured voice as live TTS."""
import asyncio
import hashlib
import json
import os
from pathlib import Path

# Importing the API for its synthesis function must not write any session data.
os.environ["TOVA_DB"] = ":memory:"
from app import DEFAULT_SPEAKER, Speech, config, speech_chunks, unsuitable_answer

folder = Path(__file__).resolve().parents[1] / "Sources" / "Prompts"
manifest = folder / "PromptCatalog.json"


async def main():
    entries = json.loads(manifest.read_text())
    for name, entry in entries.items():
        if unsuitable_answer(entry["text"]):
            raise ValueError("请检查录音文案中的服务商名称或通行指令：" + name)
    settings = [config("TTS_RESOURCE_ID"), os.getenv("TTS_SPEAKER") or DEFAULT_SPEAKER, "24000", "mp3"]
    for name, entry in entries.items():
        file = folder / (name + ".mp3")
        stamp = hashlib.sha256(json.dumps([entry["text"], *settings], ensure_ascii=False).encode())
        if file.exists():
            previous = stamp.copy()
            previous.update(file.read_bytes())
            if entry.get("recording") == previous.hexdigest():
                continue
        audio = bytearray()
        async for block in speech_chunks(Speech(text=entry["text"])):
            audio.extend(block)
        if not audio:
            raise ValueError("No audio for " + name)
        temporary = file.with_suffix(".mp3.tmp")
        temporary.write_bytes(audio)
        temporary.replace(file)
        stamp.update(audio)
        entry["recording"] = stamp.hexdigest()
        update = manifest.with_suffix(".json.tmp")
        update.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n")
        update.replace(manifest)
        print("Recorded", name, len(audio), flush=True)


if __name__ == "__main__":
    asyncio.run(main())
