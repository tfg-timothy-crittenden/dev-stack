#!/usr/bin/env bash

set -euo pipefail

python3 - <<'PY'
import json
import os
import urllib.request

BASE_URL = os.environ.get("BASE_URL", "http://localhost:8080")

def request(method, path, body=None, token=None):
    headers = {"Accept": "application/json"}

    if body is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body).encode()

    if token:
        headers["Authorization"] = f"Bearer {token}"

    req = urllib.request.Request(
        BASE_URL + path,
        data=body,
        headers=headers,
        method=method
    )

    with urllib.request.urlopen(req, timeout=30) as response:
        return response.read()

login = json.loads(request(
    "POST",
    "/users/api/auth/login",
    {"username": "rjohnson", "password": "password"}
))

token = login["token"]

assignments = {
    1: [
        (5, "STUDENT"),
        (8, "STUDENT"),
        (9, "STUDENT"),
        (12, "STUDENT"),
        (15, "STUDENT"),
        (13, "TEACHER"),
        (14, "TEACHER"),
        (10002, "TEACHER"),
        (10003, "TEACHER"),
        (10004, "TEACHER"),
        (10005, "TEACHER"),
    ],
    2: [
        (6, "STUDENT"),
        (7, "STUDENT"),
        (14, "STUDENT"),
        (15, "STUDENT"),
        (4, "TEACHER"),
        (12, "TEACHER"),
        (13, "TEACHER"),
        (10002, "TEACHER"),
        (10003, "TEACHER"),
        (10004, "TEACHER"),
        (10005, "TEACHER"),
    ],
    3: [
        (10002, "TEACHER"),
        (10003, "TEACHER"),
        (10005, "TEACHER"),
        (4, "STUDENT"),
        (11, "STUDENT"),
        (10004, "STUDENT"),
        (10, "STUDENT"),
    ],
}

for classroom_id, materials in assignments.items():
    payload = {
        "materials": [
            {
                "materialId": material_id,
                "assignedToRole": role
            }
            for material_id, role in materials
        ]
    }

    request(
        "PUT",
        f"/classrooms/api/classrooms/{classroom_id}/materials",
        payload,
        token
    )

    print(
        f"Classroom {classroom_id}: "
        f"{len(materials)} material assignments configured."
    )

print("Demonstration material assignments initialised.")
PY
