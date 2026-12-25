#!/usr/bin/env python3
"""Captura respostas HTTP REAIS da beneficios-api local para fixtures do BeneficiosCore (M7).

Uso (API local com seed fictício e COMPRA_OTP_TTL curto, ex. PT20S):
    python3 -I scripts/capture-java-fixtures.py --base-url http://127.0.0.1:18080 \
        --backend-sha <sha> --otp-ttl-seconds 20 --out Tests/BeneficiosCoreTests/Fixtures

Higiene: accessToken/refreshToken e o código OTP são substituídos por "<redacted>" ANTES de gravar.
Nunca aponta para ambiente hospedado. Dados 100% fictícios (seed R__seed_local_users.sql).
"""
import argparse
import json
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

PASSWORD = "password"  # senha pública do seed local fictício
WALLET_MEAL = "10000000-0000-0000-0000-000000000001"
REDACT = {"accessToken", "refreshToken", "codigo"}


def call(base, method, path, token=None, body=None, headers=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method)
    req.add_header("Accept", "application/json")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            raw, status, ctype = resp.read(), resp.status, resp.headers.get("Content-Type", "")
    except urllib.error.HTTPError as err:
        raw, status, ctype = err.read(), err.code, err.headers.get("Content-Type", "")
    parsed = json.loads(raw) if raw else None
    return status, ctype, parsed


def redact(value):
    if isinstance(value, dict):
        return {k: ("<redacted>" if k in REDACT and v is not None else redact(v)) for k, v in value.items()}
    if isinstance(value, list):
        return [redact(v) for v in value]
    return value


class Recorder:
    def __init__(self, out, sha):
        self.out, self.sha, self.index = pathlib.Path(out), sha, []

    def save(self, name, endpoint, result, expected, notes):
        status, ctype, body = result
        if status != expected:
            sys.exit(f"[ERRO] {name}: esperado {expected}, recebido {status}: {body}")
        doc = {"_meta": {"endpoint": endpoint, "status": status, "contentType": ctype, "backendSha": self.sha,
                         "notes": notes}, "body": redact(body)}
        text = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
        for secret in self.secrets:
            if secret and secret in text:
                sys.exit(f"[ERRO] segredo vazaria em {name}")
        (self.out / f"{name}.json").write_text(text, encoding="utf-8")
        self.index.append((name, endpoint, status))
        print(f"[OK] {name}.json  {endpoint} -> {status}")

    secrets: list = []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base-url", required=True)
    ap.add_argument("--backend-sha", required=True)
    ap.add_argument("--otp-ttl-seconds", type=int, required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    target = urllib.parse.urlparse(a.base_url)
    if target.scheme != "http" or target.hostname not in {"127.0.0.1", "localhost"} or target.username or target.path not in {"", "/"}:
        sys.exit("[ERRO] somente API local (http://127.0.0.1 ou http://localhost, sem caminho/credencial)")
    a.base_url = a.base_url.rstrip("/")
    b, rec = a.base_url, Recorder(a.out, a.backend_sha)

    def login(user):
        st, ct, body = call(b, "POST", "/auth/login", body={"username": user, "password": PASSWORD})
        assert st == 200, body
        Recorder.secrets += [body["accessToken"], body["refreshToken"]]
        return (st, ct, body)

    rh = login("rh.demo@example.invalid")[2]["accessToken"]
    colab_login = login("colaborador.demo@example.invalid")
    colab = colab_login[2]["accessToken"]
    est = login("estabelecimento.demo@example.invalid")[2]["accessToken"]
    mer = login("estabelecimento.mercado@example.invalid")[2]["accessToken"]
    outro = login("colaborador.outro@example.invalid")[2]["accessToken"]
    rec.save("login_200_com_refresh", "POST /auth/login", colab_login, 200,
             "Login com refreshToken/refreshExpiresAt (tokens <redacted>).")

    # Refresh rotativo e reuso.
    old_refresh = colab_login[2]["refreshToken"]
    refreshed = call(b, "POST", "/auth/refresh", body={"refreshToken": old_refresh})
    Recorder.secrets += [refreshed[2]["accessToken"], refreshed[2]["refreshToken"]]
    rec.save("refresh_200", "POST /auth/refresh", refreshed, 200, "Rotação: par novo (tokens <redacted>).")
    rec.save("refresh_401_reuso", "POST /auth/refresh", call(b, "POST", "/auth/refresh",
             body={"refreshToken": old_refresh}), 401, "Reapresentar refresh já usado: 401 e família revogada.")
    colab = login("colaborador.demo@example.invalid")[2]["accessToken"]  # família revogada: novo login

    st = call(b, "POST", f"/carteiras/{WALLET_MEAL}/creditos", token=rh, body={"valorCentavos": 60_000},
              headers={"Idempotency-Key": str(uuid.uuid4())})
    assert st[0] == 201, st

    def buy(token, key, cents):
        return call(b, "POST", "/compras", token=token, body={"carteiraId": WALLET_MEAL, "valorCentavos": cents},
                    headers={"Idempotency-Key": key})

    run = uuid.uuid4().hex[:8]
    approved = buy(est, f"fx-{run}-ok", 1_500)
    assert approved[0] == 201, approved
    buy(est, f"fx-{run}-saldo", 90_000)                       # 422 saldo (60000-1500 < 90000)
    time.sleep(1.1)
    buy(mer, f"fx-{run}-cat", 100)                            # 422 categoria
    time.sleep(1.1)
    pend = buy(est, f"fx-{run}-pend", 20_000)
    rec.save("compra_202", "POST /compras", pend, 202, "Pendente de OTP (valor >= limite); sem débito.")
    rec.save("compra_202_replay", "POST /compras", buy(est, f"fx-{run}-pend", 20_000), 202,
             "Replay idêntico da mesma Idempotency-Key pendente.")
    pending_id = pend[2]["compraPendenteId"]

    confs = call(b, "GET", "/carteiras/me/confirmacoes", token=colab)
    code = next(c["codigo"] for c in confs[2] if c["compraPendenteId"] == pending_id)
    Recorder.secrets.append(code)
    rec.save("confirmacoes_200", "GET /carteiras/me/confirmacoes", confs, 200,
             "Lista do colaborador; codigo <redacted> (a API devolve o OTP em claro).")
    wrong = "000000" if code != "000000" else "111111"
    confirm = lambda pid, c, tok=est: call(b, "POST", f"/compras/{pid}/confirmar", token=tok, body={"codigo": c})
    rec.save("confirmar_401_codigo", "POST /compras/{id}/confirmar", confirm(pending_id, wrong), 401,
             "OTP incorreto (401 do DOMÍNIO, com instance): conta tentativa; não é sessão.")
    rec.save("confirmar_401_sessao", "POST /compras/{id}/confirmar", confirm(pending_id, code, tok=None), 401,
             "Sem Bearer: 401 do filtro de segurança na MESMA rota (sem instance).")
    for n in range(2):                                        # 2 x 19900 (< limite OTP): saldo 18700 < 20000
        spend = buy(est, f"fx-{run}-spend-{n}", 19_900)
        assert spend[0] == 201, spend
    rec.save("confirmar_422_saldo", "POST /compras/{id}/confirmar", confirm(pending_id, code), 422,
             "Saldo insuficiente na confirmação: não consome tentativa; pendência segue PENDENTE.")
    rec.save("tentativa_200_pendente_falhas", "GET /carteiras/me/tentativas/{id}",
             call(b, "GET", f"/carteiras/me/tentativas/{attempt_for(b, colab, 20_000)}", token=colab), 200,
             "PENDING_CONFIRMATION com reasonCode null; motivos em events (CONFIRMATION_FAILED, CONFIRMATION_DECLINED).")
    call(b, "POST", f"/carteiras/{WALLET_MEAL}/creditos", token=rh, body={"valorCentavos": 10_000},
         headers={"Idempotency-Key": str(uuid.uuid4())})
    rec.save("confirmar_201", "POST /compras/{id}/confirmar", confirm(pending_id, code), 201,
             "Confirmação: débito único.")
    rec.save("confirmar_409_usada", "POST /compras/{id}/confirmar", confirm(pending_id, code), 409,
             "Pendência já utilizada.")
    call(b, "POST", f"/carteiras/{WALLET_MEAL}/creditos", token=rh, body={"valorCentavos": 50_000},
         headers={"Idempotency-Key": str(uuid.uuid4())})

    exhaust = buy(est, f"fx-{run}-exh", 20_000)
    eid = exhaust[2]["compraPendenteId"]
    for _ in range(3):
        confirm(eid, wrong)
    rec.save("confirmar_423", "POST /compras/{id}/confirmar", confirm(eid, wrong), 423, "Tentativas esgotadas.")

    expiring = buy(est, f"fx-{run}-exp", 20_000)
    xid = expiring[2]["compraPendenteId"]
    debit_id = approved[2]["lancamentoId"]
    assert call(b, "POST", f"/compras/{debit_id}/estorno", token=est)[0] == 201
    time.sleep(a.otp_ttl_seconds + 1.5)

    rec.save("vendas_200", "GET /estabelecimentos/me/vendas",
             call(b, "GET", "/estabelecimentos/me/vendas?page=0&size=50", token=est), 200,
             "Vendas do estabelecimento, uma delas estornada; estornadaEm só existe na estornada.")
    page = call(b, "GET", "/carteiras/me/tentativas?limit=50", token=colab)
    rec.save("tentativas_200", "GET /carteiras/me/tentativas", page, 200,
             "Lista com REVERSED, DECLINED (saldo e categoria), APPROVED, EXHAUSTED e EXPIRED projetado.")
    items = page[2]["items"]
    by = lambda pred: next(i["attemptId"] for i in items if pred(i))
    detail = lambda aid: call(b, "GET", f"/carteiras/me/tentativas/{aid}", token=colab)
    rec.save("tentativa_200_recusa_saldo", "GET /carteiras/me/tentativas/{id}",
             detail(by(lambda i: i["reasonCode"] == "INSUFFICIENT_FUNDS")), 200, "Recusa com availableCentsAtDecision.")
    rec.save("tentativa_200_recusa_categoria", "GET /carteiras/me/tentativas/{id}",
             detail(by(lambda i: i["reasonCode"] == "CATEGORY_MISMATCH")), 200, "Recusa de categoria.")
    rec.save("tentativa_200_estornada", "GET /carteiras/me/tentativas/{id}",
             detail(by(lambda i: i["status"] == "REVERSED")), 200, "DECIDED -> REVERSED com ledger ids.")
    rec.save("tentativa_200_esgotada", "GET /carteiras/me/tentativas/{id}",
             detail(by(lambda i: i["status"] == "EXHAUSTED")), 200, "3 CONFIRMATION_FAILED -> EXHAUSTED.")
    rec.save("tentativa_200_expirada_projetada", "GET /carteiras/me/tentativas/{id}",
             detail(by(lambda i: i["status"] == "EXPIRED")), 200, "statusSource PROJECTED_EXPIRY (sem escrita).")
    rec.save("tentativas_200_vazia", "GET /carteiras/me/tentativas",
             call(b, "GET", "/carteiras/me/tentativas", token=outro), 200, "Colaborador sem tentativas.")
    rec.save("tentativas_200_pagina", "GET /carteiras/me/tentativas",
             call(b, "GET", "/carteiras/me/tentativas?limit=2", token=colab), 200, "Página com nextCursor opaco.")
    rec.save("tentativa_404", "GET /carteiras/me/tentativas/{id}",
             call(b, "GET", f"/carteiras/me/tentativas/{items[0]['attemptId']}", token=outro), 404,
             "Tentativa de OUTRO titular: mesmo 404 de ausente.")
    rec.save("tentativas_403_perfil", "GET /carteiras/me/tentativas",
             call(b, "GET", "/carteiras/me/tentativas", token=est), 403, "ESTABELECIMENTO não lê tentativas.")
    rec.save("tentativas_400_limit", "GET /carteiras/me/tentativas",
             call(b, "GET", "/carteiras/me/tentativas?limit=99", token=colab), 400, "limit fora de 1..50.")
    rec.save("tentativas_401", "GET /carteiras/me/tentativas", call(b, "GET", "/carteiras/me/tentativas"), 401,
             "Sem Bearer.")
    rec.save("confirmar_409_expirada", "POST /compras/{id}/confirmar", confirm(xid, wrong), 409,
             "Pendência expirada (TTL curto do ambiente de captura).")


def attempt_for(base, token, cents):
    _, _, page = call(base, "GET", "/carteiras/me/tentativas?limit=50", token=token)
    return next(i["attemptId"] for i in page["items"] if i["status"] == "PENDING_CONFIRMATION" and i["amountCents"] == cents)


if __name__ == "__main__":
    main()
