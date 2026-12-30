#!/usr/bin/env python3
"""Stage public merchant details after signed website and release verification.

Only the two legal pages and a fixed footer marker may change. Never log PII.
Production API keys must never be supplied to this script or Pages.
"""
import argparse
import html
import os
from pathlib import Path
import re
import sys

MARKER = "<!-- merchant-footer-links -->"
LINKS = '<a href="subscription.html">Тариф Pro</a><a href="requisites.html">Реквизиты</a>'
PAGES = ("requisites.html", "subscription.html")
TOKENS = re.compile(r"\{\{[A-Z_]+\}\}")

def valid_inn(value):
    if not re.fullmatch(r"[0-9]{12}",value):
        return False
    digits = list(map(int,value))
    check = lambda weights: sum(a*b for a,b in zip(digits,weights))%11%10
    return digits[10]==check([7,2,4,10,3,5,9,4,6,8]) and digits[11]==check([3,7,2,4,10,3,5,9,4,6,8])

def render(root, env):
    root=Path(root)
    enabled=env.get("FOCUSELLE_PUBLISH_MERCHANT","")=="1"
    if not enabled:
        # Never publish an incomplete placeholder page.
        for filename in PAGES:
            p=root/filename
            if p.is_file():p.unlink()
        return False
    name=env.get("FOCUSELLE_SELLER_NAME","").strip()
    inn=env.get("FOCUSELLE_SELLER_INN","").strip()
    email=env.get("FOCUSELLE_SELLER_EMAIL","").strip()
    phone=env.get("FOCUSELLE_SELLER_PHONE","").strip()
    if not valid_inn(inn): raise ValueError("Missing or invalid merchant INN")
    if not 3<=len(name)<=120 or not re.fullmatch(r"[\w .'-]+",name,flags=re.UNICODE) or any(c.isdigit() for c in name):
        raise ValueError("Missing or invalid merchant name")
    if len(email)>160 or not re.fullmatch(r"[A-Za-z0-9_.+%-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,63}",email):
        raise ValueError("Missing or invalid contact email")
    if phone and not re.fullmatch(r"\+?[0-9 ()-]{7,25}",phone):
        raise ValueError("Invalid contact phone")
    phone_html=f'<br><a href="tel:{re.sub(r"[^+0-9]","",phone)}">{html.escape(phone)}</a>' if phone else ""
    fields={"SELLER_NAME": html.escape(name),"SELLER_INN":inn,"SELLER_EMAIL":html.escape(email,quote=True),"SELLER_PHONE_ROW":phone_html}
    index=root/"index.html";raw=index.read_text(encoding="utf-8")
    if raw.count(MARKER)!=1: raise ValueError("Missing or duplicate signed footer marker")
    rendered={}
    for filename in PAGES:
        source=(root/filename).read_text(encoding="utf-8")
        if not TOKENS.search(source): raise ValueError("Merchant template unavailable")
        result=TOKENS.sub(lambda m:fields[m.group()[2:-2]],source)
        if TOKENS.search(result): raise ValueError("Unresolved merchant fields")
        rendered[root/filename]=result
    rendered[index]=raw.replace(MARKER,LINKS)
    for path,body in rendered.items():
        path.write_text(body,encoding="utf-8")
    return True

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--dist",type=Path,default=Path("landing/dist"))
    args=parser.parse_args()
    try: enabled=render(args.dist,os.environ)
    except (ValueError, KeyError, OSError):
        # Exception payload could contain a secret, so deliberately omit it.
        print("Merchant publishing blocked: verify template and approved fields.",file=sys.stderr)
        return 1
    print("Approved merchant pages staged." if enabled else "Merchant pages not published.")
    return 0
if __name__=="__main__": raise SystemExit(main())
