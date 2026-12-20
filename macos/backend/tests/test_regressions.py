"""Run from macos/backend using .venv/bin/python -m unittest discover -s tests."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock

import numpy as np

from asr_pipeline import ASRPipeline, apply_replacements
from model_manager import ModelManager
from server import BackendServer


class ModelTests(unittest.TestCase):
    def test_config_without_weights_is_not_installed(self):
        with tempfile.TemporaryDirectory() as directory:
            manager = ModelManager(Path(directory))
            path = manager.model_path("mlx_whisper")
            path.mkdir()
            (path / "config.json").write_text("{}")
            self.assertFalse(manager.is_ready("mlx_whisper"))
            weights = path / "model.safetensors"
            weights.touch()
            self.assertFalse(manager.is_ready("mlx_whisper"))
            weights.write_bytes(b"example")
            self.assertTrue(manager.is_ready("mlx_whisper"))

    def test_missing_shard(self):
        with tempfile.TemporaryDirectory() as directory:
            manager = ModelManager(Path(directory))
            path = manager.model_path("mlx_whisper")
            path.mkdir()
            (path / "config.json").write_text("{}")
            (path / "model.safetensors.index.json").write_text(json.dumps({
                "weight_map": {"a": "part-1.safetensors", "b": "part-2.safetensors"},
            }))
            (path / "part-1.safetensors").write_bytes(b"data")
            self.assertFalse(manager.is_ready("mlx_whisper"))
            (path / "part-2.safetensors").write_bytes(b"data")
            self.assertTrue(manager.is_ready("mlx_whisper"))

    def test_literal_replacement(self):
        self.assertEqual(apply_replacements("foo bar", {"foo": r"\1"}), r"\1 bar")


class SessionTests(unittest.TestCase):
    def test_apple_speech_external_segment_and_translation(self):
        with tempfile.TemporaryDirectory() as directory:
            events = []
            pipeline = ASRPipeline(ModelManager(Path(directory)), emit=events.append)
            pipeline.start("s1", engine="apple-speech", translate=True)
            pipeline.record_external_segment("s1", 1, 1.5, "Hello world")
            self.assertEqual(
                [e for e in events if e["type"] == "translate_apple"],
                [{"type": "translate_apple", "idx": 1, "text": "Hello world", "session_id": "s1"}],
            )
            pipeline.record_external_translation("s1", 1, "你好世界")
            pipeline.drain()
            result = pipeline.finish()
            self.assertEqual(result["segments"][0]["text"], "Hello world")
            self.assertEqual(result["segments"][0]["translation"], "你好世界")
            pipeline.shutdown()

    def test_old_translation_cannot_overwrite_new_session(self):
        with tempfile.TemporaryDirectory() as directory:
            pipeline = ASRPipeline(ModelManager(Path(directory)), emit=lambda _: None)
            pipeline.start("first", engine="apple-speech")
            pipeline.record_external_segment("first", 1, 0.5, "First")
            pipeline.drain()
            pipeline.finish()

            pipeline.start("second", engine="apple-speech")
            pipeline.record_external_segment("second", 1, 0.5, "Second")
            pipeline.record_external_translation("first", 1, "stale")
            pipeline.drain()
            result = pipeline.finish()
            self.assertEqual(result["segments"][0]["translation"], "")
            pipeline.shutdown()

    def test_whisper_preserves_times_and_repeated_words(self):
        with tempfile.TemporaryDirectory() as directory:
            events = []
            pipeline = ASRPipeline(ModelManager(Path(directory)), emit=events.append)
            refiner = Mock()
            refiner.transcribe.side_effect = ["ok", "ok"]
            pipeline._refiner = refiner

            pipeline.start("s1", engine="mlx-whisper")
            voice = np.full(16000 // 2, 0.1, dtype=np.float32)
            silence = np.zeros(16000, dtype=np.float32)
            pipeline.feed_samples(voice)
            pipeline.feed_samples(silence)
            pipeline.feed_samples(voice)
            pipeline.feed_samples(silence)
            pipeline.drain()
            result = pipeline.finish()

            self.assertEqual([s["text"] for s in result["segments"]], ["ok", "ok"])
            refined = [e for e in events if e["type"] == "refined"]
            self.assertEqual(len(refined), 2)
            self.assertTrue(all("t" in e for e in refined))
            pipeline.shutdown()


class ProtocolTests(unittest.IsolatedAsyncioTestCase):
    async def test_native_translation_before_history_commit(self):
        with tempfile.TemporaryDirectory() as directory:
            server = BackendServer(0, "", Path(directory))
            sent = []
            ws = Mock()
            async def capture(raw):
                sent.append(json.loads(raw))
            ws.send.side_effect = capture

            await server._handle_command(ws, json.dumps({
                "cmd": "start", "session_id": "s1", "engine": "apple-speech", "translate": True,
            }))
            await server._handle_command(ws, json.dumps({
                "cmd": "external_segment", "session_id": "s1", "idx": 1, "t": 0.2, "text": "hello",
            }))
            await server._handle_command(ws, json.dumps({"cmd": "stop", "session_id": "s1"}))
            await server._handle_command(ws, json.dumps({
                "cmd": "save_translation", "session_id": "s1", "idx": 1, "translation": "你好",
            }))
            await server._handle_command(ws, json.dumps({"cmd": "finish", "session_id": "s1"}))

            sessions = server.history.list_sessions()
            self.assertEqual(len(sessions), 1)
            saved = server.history.get_session(sessions[0]["id"])
            self.assertEqual(saved["segments"][0]["translation"], "你好")
            self.assertTrue(any(m["type"] == "saved" for m in sent))
            server.pipeline.shutdown()

    async def test_batch_and_delete_all_history(self):
        with tempfile.TemporaryDirectory() as directory:
            server = BackendServer(0, "", Path(directory))
            s1 = server.history.save_session([{"idx": 1, "t": 0.0, "text": "one"}], 1.0, "apple-speech")
            s2 = server.history.save_session([{"idx": 1, "t": 0.0, "text": "two"}], 1.0, "mlx-whisper")
            s3 = server.history.save_session([{"idx": 1, "t": 0.0, "text": "three"}], 1.0, "mlx-whisper")
            self.assertEqual(len(server.history.list_sessions()), 3)

            ws = Mock()
            sent = []
            async def capture(raw):
                sent.append(json.loads(raw))
            ws.send.side_effect = capture
            server._clients.add(ws)

            await server._handle_command(ws, json.dumps({
                "cmd": "delete_histories", "ids": [s1["id"], s2["id"]],
            }))
            remaining = server.history.list_sessions()
            self.assertEqual([r["id"] for r in remaining], [s3["id"]])

            await server._handle_command(ws, json.dumps({"cmd": "delete_all_history"}))
            self.assertEqual(server.history.list_sessions(), [])
            self.assertEqual(sent[-1]["type"], "history_list")
            self.assertEqual(sent[-1]["items"], [])
            server.pipeline.shutdown()
