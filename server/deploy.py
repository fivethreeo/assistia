"""Install the Assistia endpoint alongside the saved Webeasy deployment."""
import argparse
import json
import os
from pathlib import Path
import secrets
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
config = Path(os.getenv("XDG_CONFIG_HOME") or Path.home() / ".config")
host = json.loads((config / "webeasy-php/projects/webeasy.json").read_text())["host"]


def remote(command, data=None):
    return subprocess.run(["ssh", "-oBatchMode=yes", "-S", socket, host, command], input=data, check=True)


def install(initial):
    remote("set -eu; test -f webeasy-private/current/api/database.json; "
           "test -f webeasy/.htaccess; umask 077; mkdir -p assistia-private")
    for name in ["apple-app-site-association", "assetlinks.json", "app.html", "app.js", "app.css"]:
        data = (root / "server" / name).read_bytes()
        if name in ["apple-app-site-association", "assetlinks.json"]:
            json.loads(data)
        remote(f"set -eu; umask 077; cd assistia-private; cat > {name}.new; mv {name}.new {name}", data)
    for name in ["composer.json", "composer.lock"]:
        remote(f"set -eu; umask 077; cd assistia-private; cat > {name}.new; mv {name}.new {name}", (root / "server" / name).read_bytes())
    remote("cd assistia-private && composer install --no-dev --no-plugins --no-scripts --no-interaction --no-progress")
    for name in ["db.php", "manage.php", "invitations.php", "schedule.php", "swaps.php", "pdf.php", "api.php", "index.php"]:
        remote(f"set -eu; umask 077; cd assistia-private; cat > {name}.new; "
               f"php -l {name}.new; mv {name}.new {name}", (root / "server" / name).read_bytes())
        if name == "manage.php":
            remote("php assistia-private/manage.php invitations")
    if initial:
        directory = config / "assistia"
        directory.mkdir(mode=0o700, exist_ok=True)
        password_file = directory / "admin-password"
        if password_file.exists():
            raise SystemExit("Admin already initialized; deploy without --init")
        plan = json.loads((root / "server/seed.json").read_text())
        names = json.loads((root / "Assistia/LocalRoster.json").read_text())
        plan["people"] = sorted(names[name] for name in plan["people"])
        for day in plan["base"]["days"]:
            for shift in day:
                if shift.get("person"):
                    shift["person"] = names[shift["person"]]
        remote("php assistia-private/manage.php init", json.dumps(plan).encode())
        password = secrets.token_urlsafe(24)
        with os.fdopen(os.open(password_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            f.write(password + "\n")
        remote("php assistia-private/manage.php account admin --admin", password.encode())
    remote(r"""set -eu
        test -d webeasy/assistia || mkdir -m 711 webeasy/assistia
        cp assistia-private/index.php webeasy/assistia/index.php
        chmod 640 webeasy/assistia/index.php
        if ! grep -qF '# Assistia verified links' webeasy/.htaccess; then
            grep -qxF 'RewriteEngine On' webeasy/.htaccess
            cp -p webeasy/.htaccess "assistia-private/htaccess.$(date +%s)"
            sed -e '/^RewriteRule \^assistia\/\$ assistia\/index.php \[END\]$/d' \
                -e '/^RewriteEngine On$/a # Assistia verified links\nRewriteRule ^assistia/(invite)?$ assistia/index.php [END]\nRewriteRule ^[.]well-known/(apple-app-site-association|assetlinks[.]json)$ assistia/index.php [END]' \
                webeasy/.htaccess > assistia-private/htaccess.new
            chmod 644 assistia-private/htaccess.new
            mv assistia-private/htaccess.new webeasy/.htaccess
        fi""")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--init", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        socket = tmp + "/ssh"
        subprocess.run(["ssh", "-4", "-oBatchMode=yes", "-M", "-S", socket, "-fN", host], check=True)
        try:
            install(args.init)
        finally:
            subprocess.run(["ssh", "-S", socket, "-O", "exit", host], check=True)
