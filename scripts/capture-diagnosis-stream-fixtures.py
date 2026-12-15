#!/usr/bin/env python3
"""Captura respostas REAIS de POST /v1/diagnoses/stream (benefits-intelligence feat/ops 6eb3d81) para o BeneficiosCore.

Stack local própria com ENABLE_STREAMING=true (e uma segunda execução com --disabled para o 503). O corpo SSE é
gravado byte a byte como texto em `body`; erros JSON antes do stream, como objeto. Token nunca gravado.
    python3 -I scripts/capture-diagnosis-stream-fixtures.py --java http://127.0.0.1:18380 --api http://127.0.0.1:18300 \
        --stack-sha 6eb3d81 --out Tests/BeneficiosCoreTests/Fixtures [--disabled]
"""
import argparse
import json
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

QUESTION = "O que aconteceu com a compra?"


def local_origin(url):
    u = urllib.parse.urlparse(url)
    if u.scheme != "http" or u.hostname not in {"127.0.0.1", "localhost"} or u.path not in {"", "/"} or u.username:
        sys.exit(f"[ERRO] somente loopback: {url}")
    return url.rstrip("/")


def call(base, method, path, token=None, body=None, accept="application/json"):
    req = urllib.request.Request(base + path, method=method, data=None if body is None else json.dumps(body).encode())
    req.add_header("Accept", accept)
    if body is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, r.headers.get("Content-Type", ""), r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Content-Type", ""), e.read()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--java", required=True)
    ap.add_argument("--api", required=True)
    ap.add_argument("--stack-sha", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--disabled", action="store_true")
    a = ap.parse_args()
    java, api, out = local_origin(a.java), local_origin(a.api), pathlib.Path(a.out)
    secrets = []

    def login(user):
        st, _, raw = call(java, "POST", "/auth/login", body={"username": user + "@example.invalid", "password": "password"})
        body = json.loads(raw)
        assert st == 200, body
        secrets.extend([body["accessToken"], body["refreshToken"]])
        return body["accessToken"]

    def stream(token, body):
        return call(api, "POST", "/v1/diagnoses/stream", token, body, accept="text/event-stream")

    def save(name, result, expected, notes, request=None):
        status, ctype, raw = result
        if status != expected:
            sys.exit(f"[ERRO] {name}: esperado {expected}, recebido {status}: {raw[:300]!r}")
        text_body = raw.decode("utf-8")
        body = text_body if ctype.startswith("text/event-stream") else json.loads(text_body)
        doc = {"_meta": {"endpoint": "POST /v1/diagnoses/stream", "status": status, "contentType": ctype,
                         "stackSha": a.stack_sha, "javaSha": "f73fd24", "aiMode": "rules", "notes": notes,
                         "streaming": not a.disabled},
               "body": body}
        if request is not None:
            doc["_meta"]["request"] = request
        text = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
        if any(s in text for s in secrets):
            sys.exit(f"[ERRO] segredo vazaria em {name}")
        (out / f"{name}.json").write_text(text, encoding="utf-8")
        kinds = [ln[7:] for ln in text_body.splitlines() if ln.startswith("event: ")]
        print(f"[OK] {name}.json -> {status} {ctype} eventos={kinds}")

    user = login("colaborador.demo")
    _, _, raw = call(java, "GET", "/carteiras/me/tentativas?limit=50", user)
    rows = json.loads(raw)["items"]

    def find(status, amount, reason=None):
        m = [r for r in rows if r["status"] == status and r["amountCents"] == amount and r.get("reasonCode") == reason]
        assert len(m) == 1, (status, amount, reason, len(m))
        return m[0]["attemptId"]

    cat = {"attemptId": find("DECLINED", 8200, "CATEGORY_MISMATCH"), "question": QUESTION}
    if a.disabled:
        save("stream_503_desligado", stream(user, cat), 503, "ENABLE_STREAMING=false: 503 JSON antes do stream.", cat)
        return

    save("stream_200_explicada", stream(user, cat), 200, "A via stream: progress -> result EXPLAINED.", cat)
    pend = {"attemptId": find("PENDING_CONFIRMATION", 20000), "question": QUESTION}
    save("stream_200_pendente", stream(user, pend), 200, "C via stream: result STATUS_ONLY.", pend)
    free = {"question": "Por que minha compra não passou?"}
    save("stream_200_selecao", stream(user, free), 200, "Sem seletor: result NEEDS_SELECTION.", free)
    save("stream_401", stream("invalido", free), 401, "Bearer inválido: 401 JSON antes do stream.")
    otp = {"question": "Meu código é 482913, por que não passou?"}
    save("stream_422_segredo", stream(user, otp), 422, "Barreira de segredo antes do stream.",
         {"question": "<pergunta com código fictício>"})
    time.sleep(1)
    outro = login("colaborador.outro")
    st = stream(outro, cat)
    expected = st[0]
    save("stream_404_alheia", st, expected,
         "Tentativa de outro titular: " + ("evento error 404 após autorização." if expected == 200 else "404 JSON antes do stream."), cat)


if __name__ == "__main__":
    main()
