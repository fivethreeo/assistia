"""Create or update a staff login on the configured Assistia server."""
import getpass
import shlex
import subprocess

from deploy import host


def main():
    login = input("Brukernavn: ").strip()
    employee = input("Navn i turnusen: ").strip()
    if not employee or employee.startswith("-") or login.lower() == "admin":
        raise SystemExit("Ugyldig medarbeider eller brukernavn.")
    password = getpass.getpass("Nytt passord (12–72 byte): ")
    if password != getpass.getpass("Gjenta passord: "):
        raise SystemExit("Passordene er ikke like.")
    command = shlex.join(["php", "assistia-private/manage.php", "account", login, employee])
    subprocess.run(["ssh", "-oBatchMode=yes", host, command], input=password.encode(), check=True)


if __name__ == "__main__":
    main()
