#!/usr/bin/env python3
"""Démon de transcription Parakeet pour Goldodict.

Même protocole que `goldodict_whisper.py` : des commandes JSON sur stdin, une par
ligne, des réponses de même sur stdout. Le modèle reste chargé entre deux dictées.

L'audio est reçu en PCM brut, virgule flottante 32 bits, 16 kHz, mono, écrit dans
un fichier temporaire par l'application.

**`transcribe()` de parakeet-mlx n'est pas utilisée.** Elle prend un chemin et le
fait lire par `load_audio`, qui appelle ffmpeg — absent de la machine, et écarté
par construction dans ce projet. Sa mécanique interne, elle, prend un tableau MLX :

    audio_data = load_audio(path, sample_rate, dtype)   # l'étape ffmpeg
    mel = get_logmel(audio_data, preprocessor_config)
    result = generate(mel)[0]

On reprend les deux dernières lignes en fournissant le tableau soi-même, ce qui
court-circuite ffmpeg exactement comme le fait le démon Whisper.

Commandes
    {"cmd": "ping"}
    {"cmd": "load", "model": "mlx-community/parakeet-tdt-0.6b-v3"}
    {"cmd": "transcribe", "path": "/tmp/x.f32"}
"""

import json
import sys
import traceback

# La v3 est la première multilingue : la v2 et les précédentes sont anglaises
# uniquement, ce qui les rend inutilisables ici.
DEFAULT_MODEL = "mlx-community/parakeet-tdt-0.6b-v3"
SAMPLE_RATE = 16000

_state = {"model": None, "name": None}


def respond(payload):
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def ensure_model(name):
    """Charge le modèle, ou rend celui déjà en mémoire s'il ne change pas."""
    from parakeet_mlx import from_pretrained

    name = name or _state["name"] or DEFAULT_MODEL
    if _state["model"] is not None and _state["name"] == name:
        return _state["model"]

    model = from_pretrained(name)
    _state["model"] = model
    _state["name"] = name
    return model


def do_transcribe(request):
    import mlx.core as mx
    import numpy as np
    from parakeet_mlx.audio import get_logmel

    model = ensure_model(request.get("model"))

    audio = np.fromfile(request["path"], dtype=np.float32)
    if audio.size == 0:
        return {"ok": True, "text": "", "seconds": 0.0}

    # Le préprocesseur du modèle porte la fréquence qu'il attend. Elle vaut 16 kHz
    # sur les Parakeet publiés, soit le format que la capture produit déjà, mais la
    # lire plutôt que la supposer évite un rééchantillonnage silencieux.
    expected = model.preprocessor_config.sample_rate
    if expected != SAMPLE_RATE:
        return {
            "ok": False,
            "error": f"le modèle attend {expected} Hz, la capture fournit {SAMPLE_RATE} Hz",
        }

    # Le tableau reste en virgule flottante 32 bits, et ce n'est pas indifférent.
    # `get_logmel` réinterprète la STFT avec `mx.view` vers le dtype d'entrée, ce
    # qui suppose des flottants de quatre octets. En bfloat16 le nombre de bins
    # double, et le produit matriciel contre le banc de filtres est refusé :
    # « (128,257) must match (514,803) ».
    mel = get_logmel(mx.array(audio, dtype=mx.float32), model.preprocessor_config)
    result = model.generate(mel)[0]

    return {
        "ok": True,
        "text": (result.text or "").strip(),
        "seconds": round(audio.size / SAMPLE_RATE, 3),
    }


def handle(request):
    command = request.get("cmd")

    if command == "ping":
        return {"ok": True, "pong": True}

    if command == "load":
        ensure_model(request.get("model"))
        return {"ok": True, "model": _state["name"]}

    if command == "transcribe":
        return do_transcribe(request)

    return {"ok": False, "error": f"commande inconnue : {command}"}


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except json.JSONDecodeError as error:
            respond({"ok": False, "error": f"JSON invalide : {error}"})
            continue

        try:
            respond(handle(request))
        except Exception as error:  # noqa: BLE001
            respond({
                "ok": False,
                "error": str(error),
                "trace": traceback.format_exc(limit=3),
            })


if __name__ == "__main__":
    main()
