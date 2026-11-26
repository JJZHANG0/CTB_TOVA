import base64
import os
import time
import unittest
import uuid
from unittest.mock import AsyncMock, patch

os.environ.update(TOVA_DB=":memory:",TOVA_CLIENT_TOKEN="fixture-device")
from fastapi.testclient import TestClient
import app

client=TestClient(app.app,headers={"Authorization":"Bearer fixture-device"})
class SessionTests(unittest.TestCase):
    def setUp(self):
        self.url="/api/v1/sessions/"+client.post("/api/v1/sessions").json()["id"]
        self.frame={"jpeg":base64.b64encode(b'\xff\xd8\xfftest').decode(),"frame":str(uuid.uuid4()),"captured":time.time()}
    def test_auth(self):
        self.assertEqual(client.post("/api/v1/sessions",headers={"Authorization":"bad"}).status_code,401)
    def test_missing_provider(self):
        with patch.dict(os.environ,{"ARK_API_KEY":""}):
            self.assertEqual(client.post(self.url+"/frames",json=self.frame).status_code,503)
    def test_memory(self):
        result=dict(summary="测试摘要",objects=[],sufficient=True,confidence=.9)
        with patch.object(app,"vision",new=AsyncMock(return_value=result)) as provider:
            self.assertEqual(client.post(self.url+"/frames",json=self.frame).status_code,200)
            self.assertTrue(client.post(self.url+"/frames",json=self.frame).json()["duplicate"])
            self.assertEqual(provider.await_count,1)
            self.assertEqual(client.post(self.url+"/query",json=dict(self.frame,question="左边是什么")).json()["summary"],"测试摘要")
        self.assertEqual(len(client.get(self.url+"/memory").json()["items"]),1)
        other="/api/v1/sessions/"+client.post("/api/v1/sessions").json()["id"]
        self.assertEqual(client.get(other+"/memory").json()["items"],[])
        client.delete(self.url+"/memory")
        self.assertEqual(client.get(self.url+"/memory").json()["items"],[])
        client.delete(self.url)
        self.assertEqual(client.get(self.url+"/memory").status_code,404)
    def test_expired(self):
        app.db.execute("UPDATE session SET touched=0 WHERE id=?",(self.url.split("/")[-1],))
        self.assertEqual(client.get(self.url+"/memory").status_code,404)
    def test_stale(self):
        self.assertEqual(client.post(self.url+"/frames",json=dict(self.frame,captured=0)).status_code,422)
    def test_historical_question_uses_memory_branch(self):
        async def branch(sid,frame,history=None):
            return dict(summary="之前看到过椅子" if history else "当前未确认",objects=[],sufficient=True,confidence=.91)
        with patch.dict(os.environ,{"LLM_ENDPOINT_ID":""}),patch.object(app,"vision",side_effect=branch):
            client.post(self.url+"/frames",json=self.frame)
            answer=client.post(self.url+"/query",json=dict(self.frame,question="刚才看到什么"))
            self.assertEqual(answer.json()["summary"],"之前看到过椅子")

    def test_session_budget(self):
        sid=self.url.split("/")[-1]
        for _ in range(120): app.reserve(sid)
        with self.assertRaises(app.HTTPException) as error: app.reserve(sid)
        self.assertEqual(error.exception.status_code,429)

    def test_voice_resource_not_configured(self):
        from starlette.websockets import WebSocketDisconnect
        with patch.dict(os.environ,{"ASR_API_KEY":""}):
            with self.assertRaises(WebSocketDisconnect):
                with client.websocket_connect(self.url+"/voice"): pass
