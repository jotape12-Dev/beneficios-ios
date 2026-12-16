#!/usr/bin/env python3
"""Captura respostas REAIS de GET /v1/merchants/nearby (benefits-intelligence feat/ops 406d411, ENABLE_MERCHANTS=true).
    python3 -I scripts/capture-merchants-fixtures.py --java http://127.0.0.1:18480 --api http://127.0.0.1:18400 \
        --stack-sha 406d411 --out Tests/BeneficiosCoreTests/Fixtures
Posições são as fictícias de fixtures/m5/units.json, já arredondadas a 2 casas como o app envia. Token nunca gravado."""
import argparse, json, pathlib, sys, urllib.error, urllib.parse, urllib.request


def local_origin(url):
    u = urllib.parse.urlparse(url)
    if u.scheme != "http" or u.hostname not in {"127.0.0.1", "localhost"} or u.path not in {"", "/"} or u.username:
        sys.exit(f"[ERRO] somente loopback: {url}")
    return url.rstrip("/")


def call(base, method, path, token=None, body=None):
    req = urllib.request.Request(base + path, method=method, data=None if body is None else json.dumps(body).encode())
    req.add_header("Accept", "application/json")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, r.headers.get("Content-Type", ""), json.loads(r.read())
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, e.headers.get("Content-Type", ""), json.loads(raw) if raw else None


def main():
    ap = argparse.ArgumentParser()
    for k in ("--java", "--api", "--stack-sha", "--out"):
        ap.add_argument(k, required=True)
    a = ap.parse_args()
    java, api, out = local_origin(a.java), local_origin(a.api), pathlib.Path(a.out)
    secrets = []

    def login(user):
        st, _, body = call(java, "POST", "/auth/login", body={"username": user + "@example.invalid", "password": "password"})
        assert st == 200, body
        secrets.extend([body["accessToken"], body["refreshToken"]])
        return body["accessToken"]

    def save(name, query, token, expected, notes):
        status, ctype, body = call(api, "GET", "/v1/merchants/nearby?" + urllib.parse.urlencode(query), token)
        if status != expected:
            sys.exit(f"[ERRO] {name}: esperado {expected}, recebido {status}: {body}")
        doc = {"_meta": {"endpoint": "GET /v1/merchants/nearby", "status": status, "contentType": ctype,
                         "stackSha": a.stack_sha, "javaSha": "f73fd24", "query": query, "notes": notes}, "body": body}
        text = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
        if any(s in text for s in secrets):
            sys.exit(f"[ERRO] segredo vazaria em {name}")
        (out / f"{name}.json").write_text(text, encoding="utf-8")
        n = len(body.get("items", [])) if isinstance(body, dict) else "-"
        print(f"[OK] {name}.json -> {status} itens={n}")

    user = login("colaborador.demo")
    near = {"category": "REFEICAO", "lat": "-23.55", "lon": "-46.64", "radiusM": "2000"}
    save("merchants_200_proximos", near, user, 200, "Por posição aproximada (2 casas), raio 2 km.")
    save("merchants_200_alimentacao", {**near, "category": "ALIMENTACAO"}, user, 200, "Categoria ALIMENTACAO.")
    save("merchants_200_bairro", {"category": "REFEICAO", "neighborhood": "Bairro Aurora"}, user, 200,
         "Alternativa por bairro, sem localização.")
    save("merchants_200_vazio", {"category": "REFEICAO", "neighborhood": "Bairro Inexistente"}, user, 200, "Nenhum resultado.")
    save("merchants_422_ambos", {**near, "neighborhood": "Bairro Aurora"}, user, 422, "Posição E bairro juntos.")
    save("merchants_422_nenhum", {"category": "REFEICAO"}, user, 422, "Sem posição nem bairro.")
    save("merchants_401", near, "invalido", 401, "Bearer inválido.")
    save("merchants_403", near, login("rh.demo"), 403, "Perfil RH.")


if __name__ == "__main__":
    main()
