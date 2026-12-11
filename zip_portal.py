import os
import shutil
from flask import Flask, send_from_directory, redirect, render_template_string, request, Response
from functools import wraps

BASE_DIR = os.environ.get("DEMO_BASE_DIR", "/home/ubuntu/client-demos")
ZIPS_DIR = os.path.join(BASE_DIR, "zips")
PROJ_DIR = os.path.join(BASE_DIR, "projects")
ADMIN_USER = os.environ.get("PORTAL_USER", "admin")
ADMIN_PASS = os.environ.get("PORTAL_PASSWORD", "")

app = Flask(__name__)
os.makedirs(ZIPS_DIR, exist_ok=True)
os.makedirs(PROJ_DIR, exist_ok=True)

HTML = """
<!DOCTYPE html><html><head><title>Client ZIPs</title>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
body{font-family:system-ui,sans-serif;background:#111;color:#fff;padding:20px;max-width:760px;margin:auto}
h2{margin:0 0 6px} .sub{color:#aaa;margin:0 0 18px;font-size:14px}
.card{background:#1c1c1c;padding:12px 15px;margin:10px 0;border-radius:10px;display:flex;justify-content:space-between;align-items:center;gap:12px}
.name{word-break:break-all}
a{color:#38bdf8;text-decoration:none;font-weight:600}
.actions{display:flex;gap:8px}
button{background:#ef4444;color:#fff;border:none;padding:7px 12px;border-radius:6px;cursor:pointer}
.dl{background:#2563eb;color:#fff;padding:7px 12px;border-radius:6px;text-decoration:none;font-size:14px}
.empty{color:#aaa;background:#1c1c1c;padding:16px;border-radius:10px}
.top{display:flex;justify-content:space-between;align-items:center;margin-bottom:10px}
</style></head><body>
<div class="top"><div><h2>Client Demo ZIPs</h2><p class="sub">Download or delete generated client demo packages.</p></div>
<a class="dl" href="/">Open OpenCode</a></div>
{% for f in files %}
<div class="card"><div class="name"><a href="/zips/dl/{{f}}">{{f}}</a></div>
<div class="actions">
<a class="dl" href="/zips/dl/{{f}}">Download</a>
<form method="post" action="/zips/del/{{f}}" onsubmit="return confirm('Delete {{f}}?')">
<button type="submit">Delete</button></form></div></div>
{% else %}<div class="empty">No ZIP files yet.</div>{% endfor %}
</body></html>
"""

def check_auth(u, p):
    if not ADMIN_PASS:
        return True
    return u == ADMIN_USER and p == ADMIN_PASS

def require_auth(fn):
    @wraps(fn)
    def inner(*a, **kw):
        auth = request.authorization
        if not auth or not check_auth(auth.username, auth.password):
            return Response("Authentication required", 401, {"WWW-Authenticate": 'Basic realm="Client ZIPs"'})
        return fn(*a, **kw)
    return inner

@app.route("/zips/")
@app.route("/zips")
@require_auth
def index():
    files = sorted([f for f in os.listdir(ZIPS_DIR) if f.endswith(".zip")], reverse=True)
    return render_template_string(HTML, files=files)

@app.route("/zips/dl/<name>")
@require_auth
def download(name):
    safe = os.path.basename(name)
    return send_from_directory(ZIPS_DIR, safe, as_attachment=True)

@app.route("/zips/del/<name>", methods=["POST"])
@require_auth
def delete(name):
    safe = os.path.basename(name)
    zp = os.path.join(ZIPS_DIR, safe)
    if os.path.exists(zp):
        os.remove(zp)
    slug = safe[:-4] if safe.endswith(".zip") else safe
    pp = os.path.join(PROJ_DIR, os.path.basename(slug))
    if os.path.exists(pp) and os.path.isdir(pp):
        shutil.rmtree(pp)
    return redirect("/zips/")

@app.get("/healthz")
def health():
    return {"ok": True}

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ.get("PORTAL_PORT", "8080")))
