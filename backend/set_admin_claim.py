"""Grants (or removes) the LearnLite administrator claim on a Firebase account.

Optional. The claim is NOT what authorizes an administrator: the backend
allows the admin routes (and the admin web interface) only for UIDs listed in
FIREBASE_ADMIN_UIDS, checked by ``require_admin`` in learnlite_api/main.py.
The claim only mirrors that list in the account's ID token. So this script
refuses to grant it unless the UID is already in FIREBASE_ADMIN_UIDS and the
account's email is verified. Removing a UID from the list revokes server
access at once; run with --remove as well to clear the claim.

Custom claims can only be set with the Firebase Admin SDK, which needs a
service-account JSON (OWNER_ACTIONS.md §7).

Usage, from backend/:
    $env:FIREBASE_ADMIN_CREDENTIALS = "C:\\secure\\learnlite-admin.json"
    $env:FIREBASE_ADMIN_UIDS = "<uid>[,<uid>...]"
    .venv\\Scripts\\python set_admin_claim.py <firebase-uid>
    .venv\\Scripts\\python set_admin_claim.py <firebase-uid> --remove

The account must sign out and sign in again (or wait up to an hour) before the
changed claim is in its token.
"""

import argparse
import os
import sys

import firebase_admin
from firebase_admin import auth, credentials


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("uid", help="Firebase UID of the account")
    parser.add_argument(
        "--remove", action="store_true", help="remove the admin claim instead"
    )
    args = parser.parse_args()

    key_path = os.environ.get("FIREBASE_ADMIN_CREDENTIALS", "").strip()
    if not key_path or not os.path.isfile(key_path):
        print(
            "Set FIREBASE_ADMIN_CREDENTIALS to the service-account JSON path.",
            file=sys.stderr,
        )
        return 2

    # Same parsing as Settings.firebase_admin_uids in learnlite_api/main.py.
    trusted = {
        item.strip()
        for item in os.environ.get("FIREBASE_ADMIN_UIDS", "").split(",")
        if item.strip()
    }
    if not args.remove and args.uid not in trusted:
        print(
            "Refused: this UID is not in FIREBASE_ADMIN_UIDS, the backend's "
            "list of authorized administrators. Add it there first.",
            file=sys.stderr,
        )
        return 3

    firebase_admin.initialize_app(credentials.Certificate(key_path))
    user = auth.get_user(args.uid)
    if not args.remove and not user.email_verified:
        print(
            "Refused: the account's email is not verified. The backend "
            "rejects unverified accounts.",
            file=sys.stderr,
        )
        return 3
    claims = dict(user.custom_claims or {})
    if args.remove:
        claims.pop("admin", None)
    else:
        claims["admin"] = True
    auth.set_custom_user_claims(args.uid, claims or None)

    state = "removed from" if args.remove else "granted to"
    print(f"Admin claim {state} {user.email or args.uid}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
