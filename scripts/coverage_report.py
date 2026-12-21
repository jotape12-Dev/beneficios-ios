#!/usr/bin/env python3
"""Relatório de cobertura de linhas (informativo, sem meta mínima: não reprova a CI).

uso: coverage_report.py <Test.xcresult> <DerivedData>

- App (BeneficiosApp): `xccov` sobre o xcresult.
- Pacote BeneficiosCore: `llvm-cov` sobre o Coverage.profdata e o binário do pacote, porque o xccov lista o pacote
  com 0/0 linhas mesmo instrumentado (o código vai num framework PackageProduct que o relatório não associa).
"""
import glob
import json
import subprocess
import sys


def xccov(xcresult):
    out = subprocess.run(["xcrun", "xccov", "view", "--report", "--json", xcresult],
                         capture_output=True, text=True, check=True).stdout
    for target in json.loads(out)["targets"]:
        if target["name"] == "BeneficiosApp.app":
            return [(f["name"], f["coveredLines"], f["executableLines"]) for f in target["files"]]
    return []


def llvm_cov(derived):
    profdata = glob.glob(f"{derived}/**/Coverage.profdata", recursive=True)
    binary = glob.glob(f"{derived}/Build/Products/*/BeneficiosApp.app/Frameworks/*PackageProduct.framework/*PackageProduct")
    if not profdata or not binary:
        return []
    out = subprocess.run(["xcrun", "llvm-cov", "export", "-summary-only", "-instr-profile", profdata[0], binary[0]],
                         capture_output=True, text=True, check=True).stdout
    return [(f["filename"].split("/")[-1], f["summary"]["lines"]["covered"], f["summary"]["lines"]["count"])
            for f in json.loads(out)["data"][0]["files"] if "/Sources/BeneficiosCore/" in f["filename"]]


def table(title, rows):
    covered = sum(r[1] for r in rows)
    total = sum(r[2] for r in rows)
    lines = [f"### {title}: {100 * covered / total:.1f}% ({covered}/{total} linhas)" if total else f"### {title}: sem dados",
             "", "| Arquivo | Linhas | % |", "|---|---:|---:|"]
    for name, cov, cnt in sorted(rows, key=lambda r: (r[1] / r[2] if r[2] else 1, r[0])):
        lines.append(f"| {name} | {cov}/{cnt} | {100 * cov / cnt:.1f} |" if cnt else f"| {name} | 0/0 | - |")
    return "\n".join(lines)


def main():
    xcresult, derived = sys.argv[1], sys.argv[2]
    print("## Cobertura de linhas (informativa)\n")
    print(table("BeneficiosCore (pacote)", llvm_cov(derived)) + "\n")
    print(table("BeneficiosApp (app)", xccov(xcresult)) + "\n")
    print("Views SwiftUI não são exercitadas pelos testes unitários; os UITests não rodam nesta CI.")


if __name__ == "__main__":
    main()
