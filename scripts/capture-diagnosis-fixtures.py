#!/usr/bin/env python3
"""Captura respostas REAIS do serviço de diagnóstico (benefits-intelligence, feat/stack) para o BeneficiosCore.

Pré-requisito: stack local própria (`make up` + `make seed`) com Java e Python em loopback, AI_MODE=rules.
    python3 -I scripts/capture-diagnosis-fixtures.py --java http://127.0.0.1:18280 --api http://127.0.0.1:18200 \
        --stack-sha <sha> --java-container <nome> --out Tests/BeneficiosCoreTests/Fixtures

Higiene: o JWT só vai no header; o script aborta se o token aparecer em qualquer corpo gravado. Nenhuma rota de
confirmação (OTP) é chamada. Dados fictícios do seed (casos A–G, L do README da stack).
"""
import argparse
import json
import pathlib
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from zoneinfo import ZoneInfo

LOCAL = ZoneInfo("America/Sao_Paulo")  # fuso fixo do serviço para filters.localDate
QUESTION = "O que aconteceu com a compra?"


def local_origin(url):
    u = urllib.parse.urlparse(url)
    if u.scheme != "http" or u.hostname not in {"127.0.0.1", "localhost"} or u.path not in {"", "/"} or u.username:
        sys.exit(f"[ERRO] somente loopback: {url}")
    return url.rstrip("/")


def call(base, method, path, token=None, body=None):
    req = urllib.request.Request(base + path, method=method,
                                 data=None if body is None else json.dumps(body).encode())
    req.add_header("Accept", "application/json")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            raw, status, ctype = r.read(), r.status, r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        raw, status, ctype = e.read(), e.code, e.headers.get("Content-Type", "")
    return status, ctype, (json.loads(raw) if raw else None)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--java", required=True)
    ap.add_argument("--api", required=True)
    ap.add_argument("--stack-sha", required=True)
    ap.add_argument("--java-container", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    java, api, out = local_origin(a.java), local_origin(a.api), pathlib.Path(a.out)
    secrets = []

    def login(user):
        st, _, body = call(java, "POST", "/auth/login", body={"username": user + "@example.invalid", "password": "password"})
        assert st == 200, body
        secrets.extend([body["accessToken"], body["refreshToken"]])
        return body["accessToken"]

    def save(name, endpoint, result, expected, notes, request=None):
        status, ctype, body = result
        if status != expected:
            sys.exit(f"[ERRO] {name}: esperado {expected}, recebido {status}: {body}")
        doc = {"_meta": {"endpoint": endpoint, "status": status, "contentType": ctype, "stackSha": a.stack_sha,
                         "javaSha": "f73fd24", "aiMode": "rules", "notes": notes}, "body": body}
        if request is not None:
            doc["_meta"]["request"] = request
        text = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
        if any(s in text for s in secrets):
            sys.exit(f"[ERRO] segredo vazaria em {name}")
        (out / f"{name}.json").write_text(text, encoding="utf-8")
        print(f"[OK] {name}.json {endpoint} -> {status}")

    user = login("colaborador.demo")

    def diagnose(body, token=user):
        # Limite de 10 leituras/min por identidade: um 429 inesperado espera a janela e repete uma vez.
        r = call(api, "POST", "/v1/diagnoses", token, body)
        if r[0] == 429:
            time.sleep(62)
            r = call(api, "POST", "/v1/diagnoses", token, body)
        return r

    _, _, page = call(java, "GET", "/carteiras/me/tentativas?limit=50", user)
    rows = page["items"]

    def find(status, amount, reason=None):
        m = [r for r in rows if r["status"] == status and r["amountCents"] == amount and r.get("reasonCode") == reason]
        assert len(m) == 1, (status, amount, reason, len(m))
        return m[0]

    cases = {
        "diag_200_explicada_categoria": (find("DECLINED", 8200, "CATEGORY_MISMATCH"), "A: recusa por categoria."),
        "diag_200_explicada_saldo": (find("DECLINED", 8200, "INSUFFICIENT_FUNDS"), "B: saldo histórico na decisão."),
        "diag_200_pendente": (find("PENDING_CONFIRMATION", 20000), "C: pendência — STATUS_ONLY, sem OTP."),
        "diag_200_aprovada": (find("APPROVED", 20000), "D: aprovada após confirmação."),
        "diag_200_estornada": (find("REVERSED", 5000), "E: estornada."),
    }
    for name, (row, notes) in cases.items():
        req = {"attemptId": row["attemptId"], "question": QUESTION}
        save(name, "POST /v1/diagnoses", diagnose(req), 200, notes, req)

    day = datetime.fromisoformat(find("DECLINED", 8100, "CATEGORY_MISMATCH")["occurredAt"]).astimezone(LOCAL).date()
    sel = {"question": QUESTION, "filters": {"localDate": day.isoformat(), "amountCents": 8100}}
    selection = diagnose(sel)
    save("diag_200_selecao", "POST /v1/diagnoses", selection, 200, "F: duas tentativas no dia => NEEDS_SELECTION.", sel)
    chosen = {"attemptId": selection[2]["candidates"][0]["attemptId"], "question": QUESTION}
    save("diag_200_selecionada", "POST /v1/diagnoses", diagnose(chosen), 200, "F: candidato escolhido.", chosen)
    gap = {"question": QUESTION, "filters": {"localDate": day.isoformat(), "amountCents": 8101}}
    save("diag_200_evidencia_insuficiente", "POST /v1/diagnoses", diagnose(gap), 200,
         "G: sem correspondência => INSUFFICIENT_EVIDENCE + supportDraft.", gap)
    free = {"question": "Por que minha compra de ontem não passou?"}
    save("diag_200_sem_seletor", "POST /v1/diagnoses", diagnose(free), 200, "Pergunta livre sem seletor.", free)

    time.sleep(62)
    save("diag_attempts_200", "GET /v1/attempts", call(api, "GET", "/v1/attempts?limit=50", user), 200,
         "Projeção mínima (reasonCode sempre null).")
    save("diag_attempts_200_pagina", "GET /v1/attempts", call(api, "GET", "/v1/attempts?limit=2", user), 200,
         "Página com nextCursor opaco.")
    both = {"question": QUESTION, "attemptId": cases["diag_200_aprovada"][0]["attemptId"],
            "filters": {"localDate": day.isoformat(), "amountCents": 8100}}
    save("diag_422_entrada", "POST /v1/diagnoses", call(api, "POST", "/v1/diagnoses", user, both), 422,
         "attemptId e filters juntos (proibido pelo contrato).", both)
    otp = {"question": "Meu código é 482913, por que não passou?"}
    save("diag_422_segredo", "POST /v1/diagnoses", diagnose(otp), 422,
         "Barreira local de segredo: a pergunta com código é recusada sem eco.", {"question": "<pergunta com código fictício>"})
    save("diag_401", "POST /v1/diagnoses", call(api, "POST", "/v1/diagnoses", "invalido", free), 401, "Bearer inválido.")
    save("diag_403", "POST /v1/diagnoses", call(api, "POST", "/v1/diagnoses", login("rh.demo"), free), 403, "Perfil RH.")
    a_id = cases["diag_200_explicada_categoria"][0]["attemptId"]
    save("diag_404", "POST /v1/diagnoses",
         call(api, "POST", "/v1/diagnoses", login("colaborador.outro"), {"attemptId": a_id, "question": QUESTION}), 404,
         "Tentativa de outro titular.")

    time.sleep(62)
    limited = None
    for _ in range(15):
        limited = call(api, "GET", "/v1/attempts?limit=1", user)
        if limited[0] == 429:
            break
    save("diag_429", "GET /v1/attempts", limited, 429, "Limite por identidade (10/min).")

    time.sleep(62)
    subprocess.run(["docker", "stop", a.java_container], check=True, capture_output=True)
    try:
        save("diag_503", "POST /v1/diagnoses", call(api, "POST", "/v1/diagnoses", user, {"attemptId": a_id, "question": QUESTION}),
             503, "Java indisponível.")
    finally:
        subprocess.run(["docker", "start", a.java_container], check=True, capture_output=True)


if __name__ == "__main__":
    main()
