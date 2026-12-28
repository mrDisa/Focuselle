"""Generate audited static page; never accepts credentials."""
import base64, hashlib, pathlib, re, sys
if len(sys.argv) not in (3,4) or (len(sys.argv)==4 and sys.argv[3]!="--netlify-headers") or not re.fullmatch(r"[a-z0-9]{20}",sys.argv[1]):
    raise SystemExit("usage: python3 static/build.py PROJECT_REF OUTPUT.html [--netlify-headers]")
source=pathlib.Path(__file__).with_name("telegram-login.html").read_text().replace("PROJECT_REF",sys.argv[1])
for tag in ("script","style"):
    content=re.search(fr"<{tag}>(.*?)</{tag}>",source,re.S)[1]
    result=base64.b64encode(hashlib.sha256(content.encode()).digest()).decode()
    source=source.replace(tag.upper()+"_HASH",result)
output=pathlib.Path(sys.argv[2])
if len(sys.argv)==4:
    # Only use a dedicated static login-site output directory; never replace headers
    # of an existing site. Wildcard also protects extensionless alias routes.
    header_path=output.with_name("_headers")
    if header_path.exists():
        raise SystemExit("refusing to overwrite an existing _headers; use a dedicated output directory")
    policy=re.search(r'<meta http-equiv="Content-Security-Policy" content="([^"]+)">',source)[1]+"; frame-ancestors 'none'"
    header_path.write_text("/*\n  Content-Security-Policy: "+policy+"\n  X-Frame-Options: DENY\n  Referrer-Policy: no-referrer\n  X-Content-Type-Options: nosniff\n  Cache-Control: no-store\n  Permissions-Policy: camera=(), microphone=(), geolocation=()\n")
output.write_text(source)
