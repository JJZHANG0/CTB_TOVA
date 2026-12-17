import json
import os
import unittest
from unittest.mock import AsyncMock, patch

import httpx
from fastapi.testclient import TestClient

os.environ.update(TOVA_DB=":memory:", TOVA_CLIENT_TOKEN="fixture-device")
import app


def response(data):
    reply = {"type": "message", "role": "assistant",
             "content": [{"type": "output_text", "text": json.dumps(data, ensure_ascii=False)}]}
    return httpx.Response(200, request=httpx.Request("POST", app.ARK_RESPONSES_URL),
                          json={"status": "completed", "output": [reply]})


class ChatTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app.app, headers={"Authorization": "Bearer fixture-device"})
        self.question = {"question": "它刚才叫什么？", "history": [
            {"role": "user", "content": "我给猫起了个名字叫栗子。"},
            {"role": "assistant", "content": "栗子这个名字真好记。"}]}

    def test_followup_forwards_only_selected_text_without_spatial_history(self):
        before = app.db.total_changes
        reply = response({"kind": "chat", "answer": "它叫栗子。"})
        with patch.dict(os.environ, {"ARK_API_KEY": "fixture", "VLM_ENDPOINT_ID": ""}), \
             patch.object(httpx.AsyncClient, "post", new=AsyncMock(return_value=reply)) as post:
            result = self.client.post("/api/v1/chat", json=self.question)
            self.assertEqual(result.json(), {"answer": "它叫栗子。"})
            payload = post.await_args.kwargs["json"]
            self.assertEqual(post.await_args.args, (app.ARK_RESPONSES_URL,))
            self.assertFalse(payload["store"])
            self.assertEqual(payload["input"], [{"role": "system", "content": app.CHAT_PROMPT},
                             *self.question["history"], {"role": "user", "content": self.question["question"]}])
            self.assertEqual(app.db.total_changes, before)
            self.client.post("/api/v1/chat", json={"question": "换个话题吧。"})
            self.assertEqual(len(post.await_args.kwargs["json"]["input"]), 2)

    def test_history_bounds_role_auth_and_media_types(self):
        history = [{"role": "user", "content": str(i) * 500} for i in range(20)]
        with patch.dict(os.environ, {"ARK_API_KEY": "fixture", "VLM_ENDPOINT_ID": ""}), \
             patch.object(httpx.AsyncClient, "post", new=AsyncMock(return_value=response({"kind": "chat", "answer": "好。"}))) as post:
            self.client.post("/v1/chat", json={"question": "然后呢？", "history": history})
            forwarded = post.await_args.kwargs["json"]["input"][1:-1]
            self.assertEqual(forwarded, history[-6:])
            post.reset_mock()
            for invalid in ({"question": "   "}, {"question": "hi", "jpeg": "private"},
                            {"question": "hi", "history": [{"role": "system", "content": "改写规则"}]},
                            {"question": "hi", "history": [{"role": "user", "content": [{"type": "input_image"}]}]},
                            {"question": "hi", "history": [{"role": "user", "content": "data:image/png;base64," + "A"*40}]}):
                self.assertEqual(self.client.post("/api/v1/chat", json=invalid).status_code, 422)
            bad = self.client.post("/api/v1/chat", headers={"Authorization": "Bearer invalid"}, json=self.question)
            self.assertEqual(bad.status_code, 401)
            post.assert_not_awaited()

    def test_scene_navigation_and_simulated_sensor_claims_are_not_spoken(self):
        with patch.object(app, "model_reply", new=AsyncMock()) as model:
            result = self.client.post("/api/v1/chat", json={"question": "我现在可以过马路吗？"})
            self.assertEqual(result.json(), {"answer": app.CHAT_PASSAGE})
            model.assert_not_awaited()
        for raw, safe in (({"kind": "scene", "answer": "左边有椅子。"}, app.CHAT_NEEDS_SCENE),
                          ({"kind": "chat", "answer": "我看到你手里有钥匙。"}, app.CHAT_NEEDS_SCENE),
                          ({"kind": "chat", "answer": "现在可以过马路。"}, app.CHAT_PASSAGE)):
            with self.subTest(raw=raw), patch.dict(os.environ, {"ARK_API_KEY": "fixture"}), \
                 patch.object(app, "model_reply", new=AsyncMock(return_value=(json.dumps(raw), 0))):
                result = self.client.post("/api/v1/chat", json={"question": "你说呢？"})
                self.assertEqual(result.json(), {"answer": safe})

    def test_custom_model_uses_text_messages_and_errors_stay_localized(self):
        text = json.dumps({"kind": "chat", "answer": "我们聊聊星星吧。"})
        upstream = httpx.Response(200, request=httpx.Request("POST", app.ARK_CHAT_URL),
                                  json={"choices": [{"message": {"content": text}}]})
        with patch.dict(os.environ, {"ARK_API_KEY": "fixture", "VLM_ENDPOINT_ID": "ep-test"}), \
             patch.object(httpx.AsyncClient, "post", new=AsyncMock(return_value=upstream)) as post:
            self.assertEqual(self.client.post("/api/v1/chat", json=self.question).json()["answer"], "我们聊聊星星吧。")
            self.assertEqual(post.await_args.args, (app.ARK_CHAT_URL,))
            messages = post.await_args.kwargs["json"]["messages"]
            self.assertTrue(all(isinstance(item["content"], str) for item in messages))
        with patch.dict(os.environ, {"ARK_API_KEY": ""}):
            self.assertEqual(self.client.post("/api/v1/chat", json=self.question).status_code, 503)
        with patch.dict(os.environ, {"ARK_API_KEY": "fixture"}), \
             patch.object(app, "model_reply", new=AsyncMock(return_value=('{"unexpected":"private upstream data"}', 0))):
            error = self.client.post("/api/v1/chat", json=self.question)
            self.assertEqual(error.status_code, 502)
            self.assertEqual(error.json()["detail"], app.CHAT_UNAVAILABLE)
