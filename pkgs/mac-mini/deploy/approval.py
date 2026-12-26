"""One pinned iPhone, one user-verified WebAuthn assertion per exact switch."""
import hashlib
import json
import secrets
import time

from webauthn import (generate_authentication_options, generate_registration_options,
                      options_to_json, verify_authentication_response, verify_registration_response)
from webauthn.helpers import bytes_to_base64url as enc, base64url_to_bytes as dec
from webauthn.helpers.structs import (AuthenticatorAttachment, AuthenticatorSelectionCriteria,
                                     PublicKeyCredentialDescriptor, ResidentKeyRequirement,
                                     UserVerificationRequirement)

UV = UserVerificationRequirement.REQUIRED


class Refused(Exception):
    pass


def require(condition, reason="Request refused"):
    if not condition:
        raise Refused(reason)


def now():
    return int(time.time())


def challenge(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, separators=(",", ":")).encode()).digest()


def pairing(host, phone, owner):
    return dict(host=host, phone=phone, owner=owner, handle=secrets.token_urlsafe(32),
                enrollment=secrets.token_urlsafe(32), until=now() + 1800)


def expire(s):
    if s.get("pending") and s["pending"]["expires"] <= now():
        del s["pending"]
        s["result"] = "Request expired"


def request(s, rev, base, target):
    expire(s)
    require("key" in s or s.get("until", 0) > now(), "Pair the iPhone first")
    require(not any(k in s for k in ("pending", "ticket", "running")), "Another deployment exists")
    require(target != base, "Already active")
    s["pending"] = dict(action="switch", host=s["host"], revision=rev, current=base,
                        output=target, expires=now() + 1200, nonce=secrets.token_urlsafe(32))
    s.pop("result", None)


def status(s):
    expire(s)
    public = dict(paired="key" in s, result=s.get("result", "Ready"))
    if "host" in s:
        public["url"] = "https://" + s["host"] + "/"
    if "pending" in s:
        public["pending"] = s["pending"]
    if "key" not in s:
        public["pairing"] = s.get("until", 0) > now()
    return public


def page(s):
    result = status(s)
    if result.get("pairing"):
        opts = generate_registration_options(
            rp_id=s["host"], rp_name="Mac mini deployments", user_name="Deployment approval",
            user_id=dec(s["handle"]), challenge=dec(s["enrollment"]),
            authenticator_selection=AuthenticatorSelectionCriteria(
                authenticator_attachment=AuthenticatorAttachment.PLATFORM,
                resident_key=ResidentKeyRequirement.REQUIRED, require_resident_key=True,
                user_verification=UV))
    elif result["paired"] and "pending" in s:
        opts = generate_authentication_options(
            rp_id=s["host"], challenge=challenge(s["pending"]), user_verification=UV,
            allow_credentials=[PublicKeyCredentialDescriptor(id=dec(s["id"]))])
    else:
        return result
    result["options"] = json.loads(options_to_json(opts))
    return result


def verify(s, action, credential):
    expire(s)
    host = s["host"]
    kwargs = dict(credential=credential, expected_origin="https://" + host,
                  expected_rp_id=host, require_user_verification=True)
    client = json.loads(dec(credential["response"]["clientDataJSON"]))
    require(client.get("crossOrigin", False) is False and "topOrigin" not in client)
    if action == "pair":
        require("key" not in s and s["until"] > now(), "Pairing is closed")
        reg = verify_registration_response(expected_challenge=dec(s["enrollment"]), **kwargs)
        require(s["until"] > now())
        s.update(id=enc(reg.credential_id), key=enc(reg.credential_public_key), count=reg.sign_count)
        del s["until"], s["enrollment"]
        return

    require(action == "approve" and "key" in s and "pending" in s, "No pending approval")
    require(credential["id"] == s["id"] and credential["rawId"] == s["id"])
    require(credential["response"].get("userHandle") in (None, s["handle"]))
    item = s["pending"]
    proof = verify_authentication_response(
        expected_challenge=challenge(item), credential_public_key=dec(s["key"]),
        credential_current_sign_count=s["count"], **kwargs)
    require(item["expires"] > now() and enc(proof.credential_id) == s["id"])
    s["count"] = proof.new_sign_count
    # Persist consumption before notifying the worker. Never retry a failed switch.
    s["ticket"] = dict(item=s.pop("pending"), until=min(item["expires"], now() + 90))
    s["result"] = "Approved. Starting deployment"


def consume(s):
    ticket = s.pop("ticket")
    require(ticket["until"] > now(), "Approval timed out")
    s["running"] = ticket["item"]
    s["result"] = "Deploying"
    return s["running"]
