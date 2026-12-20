from __future__ import annotations

import argparse
import asyncio
import json
import logging
import signal
import sys
import threading
import traceback
from pathlib import Path
from typing import Any, Dict, Optional, Set
from urllib.parse import parse_qs, urlparse

import websockets
from websockets.asyncio.server import ServerConnection

from asr_pipeline import ASRPipeline
from exporter import export_session_docx
from history import HistoryStore
from model_manager import ModelManager, resolve_data_dir
from transcript_logger import TranscriptLogger


def _setup_error_logging(data_dir: Path) -> Path:
    logs_dir = data_dir / "logs"
    logs_dir.mkdir(parents=True, exist_ok=True)
    log_path = logs_dir / "backend_error.log"
    root = logging.getLogger("LiveSubtitle")
    root.setLevel(logging.INFO)
    if not root.handlers:
        fh = logging.FileHandler(log_path, encoding="utf-8")
        fh.setFormatter(
            logging.Formatter(
                "%(asctime)s [%(levelname)s] [%(threadName)s] %(message)s",
                datefmt="%Y-%m-%d %H:%M:%S",
            )
        )
        root.addHandler(fh)
    return log_path


class BackendServer:
    def __init__(self, port: int, token: str, data_dir: Path) -> None:
        self.port = port
        self.token = token
        self.data_dir = data_dir
        self.error_log_path = _setup_error_logging(data_dir)
        self.logger = logging.getLogger("LiveSubtitle")
        self.logger.info("BackendServer starting (data_dir=%s)", data_dir)
        self.exports_dir = data_dir / "exports"
        self.exports_dir.mkdir(parents=True, exist_ok=True)

        self.config_path = data_dir / "config.json"
        self.config = self._load_config()

        self.model_manager = ModelManager(
            data_dir=data_dir,
            hf_endpoint=str(self.config.get("network", {}).get("hf_endpoint", "")),
        )
        self.history = HistoryStore(data_dir)
        self.transcript_logger = TranscriptLogger(
            data_dir=data_dir,
            enabled=bool(self.config.get("logging", {}).get("enabled", True)),
        )

        self._loop: Optional[asyncio.AbstractEventLoop] = None
        self._clients: Set[ServerConnection] = set()
        self._owner: Optional[ServerConnection] = None
        self.pipeline = ASRPipeline(
            model_manager=self.model_manager,
            emit=self.emit_threadsafe,
            config=self.config,
            transcript_logger=self.transcript_logger,
        )

    def _load_config(self) -> Dict[str, Any]:
        if self.config_path.exists():
            try:
                return json.loads(self.config_path.read_text(encoding="utf-8"))
            except Exception:
                pass
        default_cfg = Path(__file__).resolve().parent.parent / "config.default.json"
        if default_cfg.exists():
            try:
                return json.loads(default_cfg.read_text(encoding="utf-8"))
            except Exception:
                pass
        return {}

    def emit_threadsafe(self, payload: Dict[str, Any]) -> None:
        if self._loop is None or self._loop.is_closed():
            return
        self._loop.call_soon_threadsafe(
            asyncio.create_task,
            self._broadcast(payload),
        )

    async def _broadcast(self, payload: Dict[str, Any]) -> None:
        if not self._clients:
            return
        raw = json.dumps(payload, ensure_ascii=False)
        dead: Set[ServerConnection] = set()
        for ws in list(self._clients):
            try:
                await ws.send(raw)
            except Exception:
                dead.add(ws)
        for ws in dead:
            self._clients.discard(ws)

    async def _send(self, ws: ServerConnection, payload: Dict[str, Any]) -> None:
        await ws.send(json.dumps(payload, ensure_ascii=False))

    def _verify_token(self, ws: ServerConnection) -> bool:
        if not self.token:
            return True
        path = getattr(getattr(ws, "request", None), "path", "") or ""
        parsed = urlparse(path)
        query = parse_qs(parsed.query)
        provided = (query.get("token") or [""])[0]
        return provided == self.token

    async def handle_client(self, ws: ServerConnection) -> None:
        if not self._verify_token(ws):
            await ws.close(code=4001, reason="Unauthorized")
            return

        self._clients.add(ws)
        try:
            await self._send(
                ws,
                {
                    "type": "state",
                    "recording": self.pipeline.is_recording,
                    "engine": self.pipeline.engine_name,
                    "refine_ready": self.pipeline.refine_ready,
                },
            )

            async for message in ws:
                if isinstance(message, bytes):
                    if ws is self._owner:
                        self.pipeline.feed_pcm(message)
                elif isinstance(message, str):
                    await self._handle_command(ws, message)
        except websockets.ConnectionClosed:
            pass
        finally:
            self._clients.discard(ws)
            if self._owner is ws and self.pipeline.session_id:
                await asyncio.to_thread(self.pipeline.drain)
                self._save_session()

    def _save_session(self) -> None:
        result = self.pipeline.finish()
        self._owner = None
        self.history.save_session(**result)

    async def _handle_command(self, ws: ServerConnection, raw: str) -> None:
        try:
            msg = json.loads(raw)
        except json.JSONDecodeError:
            await self._send(ws, {"type": "error", "message": "Invalid JSON command"})
            return

        cmd = str(msg.get("cmd", ""))

        session_id = str(msg.get("session_id", ""))
        if cmd in ("stop", "finish", "save_translation", "external_segment"):
            if self._owner is not ws or session_id != self.pipeline.session_id:
                return

        if cmd == "start":
            if self._owner is not None or not session_id:
                await self._send(ws, {"type": "save_failed", "session_id": session_id,
                                      "message": "录制会话仍在处理中"})
                return
            self._owner = ws
            engine = msg.get("engine")
            translate = msg.get("translate")
            self.pipeline.start(
                session_id=session_id,
                engine=str(engine) if engine else None,
                translate=bool(translate) if translate is not None else None,
            )
        elif cmd == "stop":
            await asyncio.to_thread(self.pipeline.drain)
        elif cmd == "finish":
            if self.pipeline.is_recording:
                return
            try:
                self._save_session()
            except OSError as exc:
                self.logger.exception("Failed to save history")
                await self._send(ws, {"type": "save_failed", "session_id": session_id,
                                      "message": f"历史记录保存失败: {exc}"})
                return
            await self._send(ws, {"type": "saved", "session_id": session_id})
            await self._broadcast({"type": "history_list", "items": self.history.list_sessions()})
        elif cmd == "external_segment":
            idx = int(msg.get("idx", 0))
            t = float(msg.get("t", 0.0))
            text = str(msg.get("text", ""))
            if idx > 0 and text.strip():
                self.pipeline.record_external_segment(session_id, idx, t, text)
        elif cmd == "save_translation":
            idx = int(msg.get("idx", 0))
            translation = str(msg.get("translation", ""))
            if idx > 0 and translation.strip():
                self.pipeline.record_external_translation(session_id, idx, translation)
        elif cmd == "update_config":
            cfg = msg.get("config")
            if isinstance(cfg, dict):
                self.config = cfg
                self.pipeline.apply_config(cfg)
                # Swift owns config.json. This message only updates runtime settings.
                await self._send(
                    ws,
                    {
                        "type": "state",
                        "recording": self.pipeline.is_recording,
                        "engine": self.pipeline.engine_name,
                        "refine_ready": self.pipeline.refine_ready,
                    },
                )
        elif cmd in ("check_models", "model_removed"):
            if cmd == "model_removed":
                self.pipeline.release_model(str(msg.get("key", "")))
            await self._send(
                ws,
                {
                    "type": "models_status",
                    "items": self.model_manager.status_all(),
                },
            )
        elif cmd == "download_models":
            targets = msg.get("targets") or ["mlx_whisper"]
            if isinstance(targets, list):
                threading.Thread(
                    target=self._download_worker,
                    args=([str(t) for t in targets],),
                    daemon=True,
                ).start()
        elif cmd == "list_history":
            await self._send(
                ws,
                {
                    "type": "history_list",
                    "items": self.history.list_sessions(),
                },
            )
        elif cmd == "get_history":
            session_id = str(msg.get("id", ""))
            detail = self.history.get_session(session_id)
            if detail is not None:
                await self._send(ws, {"type": "history_detail", "item": detail})
            else:
                await self._send(ws, {"type": "error", "message": f"未找到历史记录: {session_id}"})
        elif cmd == "delete_history":
            session_id = str(msg.get("id", ""))
            self.history.delete_session(session_id)
            await self._broadcast(
                {"type": "history_list", "items": self.history.list_sessions()}
            )
        elif cmd == "delete_histories":
            raw_ids = msg.get("ids") or []
            if isinstance(raw_ids, list):
                self.history.delete_sessions([str(i) for i in raw_ids])
            await self._broadcast(
                {"type": "history_list", "items": self.history.list_sessions()}
            )
        elif cmd == "delete_all_history":
            self.history.delete_all_sessions()
            await self._broadcast(
                {"type": "history_list", "items": self.history.list_sessions()}
            )
        elif cmd == "export_docx":
            session_id = str(msg.get("id", ""))
            detail = self.history.get_session(session_id)
            if detail is None:
                await self._send(ws, {"type": "error", "message": f"未找到历史记录: {session_id}"})
            else:
                out_path = await asyncio.to_thread(
                    export_session_docx, detail, self.exports_dir
                )
                self.history.update_docx_path(session_id, str(out_path))
                await self._send(
                    ws,
                    {"type": "exported", "id": session_id, "path": str(out_path)},
                )
        else:
            await self._send(ws, {"type": "error", "message": f"Unknown command: {cmd}"})

    def _download_worker(self, targets: list[str]) -> None:
        def _progress(name: str, percent: float, status: str, message: str) -> None:
            self.emit_threadsafe(
                {
                    "type": "model_progress",
                    "name": name,
                    "percent": percent,
                    "status": status,
                    "message": message,
                }
            )

        for key in targets:
            try:
                self.model_manager.download_model(key, progress_cb=_progress)
            except Exception as exc:
                self.logger.error("Model download failed (%s): %s\n%s", key, exc, traceback.format_exc())
        self.emit_threadsafe(
            {
                "type": "models_status",
                "items": self.model_manager.status_all(),
            }
        )

    async def run(self, watch_stdin: bool = True) -> None:
        self._loop = asyncio.get_running_loop()
        stop_event = asyncio.Event()

        for sig in (signal.SIGINT, signal.SIGTERM):
            try:
                self._loop.add_signal_handler(sig, stop_event.set)
            except NotImplementedError:
                pass

        if watch_stdin and not sys.stdin.isatty():
            def _watch() -> None:
                try:
                    sys.stdin.read()
                except Exception:
                    pass
                if self._loop and not self._loop.is_closed():
                    self._loop.call_soon_threadsafe(stop_event.set)

            threading.Thread(target=_watch, name="StdinWatch", daemon=True).start()

        async with websockets.serve(
            self.handle_client,
            "127.0.0.1",
            self.port,
            max_size=16 * 1024 * 1024,
        ) as server:
            sockets = server.sockets
            actual_port = sockets[0].getsockname()[1] if sockets else self.port
            print(
                json.dumps({"ready": True, "port": actual_port}),
                flush=True,
            )
            await stop_event.wait()

        self.pipeline.shutdown()


def main() -> None:
    parser = argparse.ArgumentParser(description="LiveSubtitle local WebSocket backend")
    parser.add_argument("--port", type=int, default=0, help="Port to bind (0 for ephemeral)")
    parser.add_argument("--token", type=str, default="", help="Auth token for WebSocket query")
    parser.add_argument("--data-dir", type=str, default=None, help="Application support data directory")
    parser.add_argument("--no-watch-stdin", action="store_true", help="Do not exit when stdin closes")
    args = parser.parse_args()

    data_dir = resolve_data_dir(args.data_dir)
    srv = BackendServer(port=args.port, token=args.token, data_dir=data_dir)
    asyncio.run(srv.run(watch_stdin=not args.no_watch_stdin))


if __name__ == "__main__":
    main()
