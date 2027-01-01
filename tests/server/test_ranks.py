"""The profile, the kilos of a set and the ranks, against PostgreSQL."""

import json
from datetime import datetime, timedelta

import pytest

from server import db
from server.quota import ARGENTINA
from server.strength import estimate_max, reference, season
from tests.server.conftest import Api, series

NOW = datetime.now(ARGENTINA)
YEAR = NOW.year
EMPTY = dict.fromkeys(("weight_kg", "height_cm", "birth_year", "sex"))
MAN = {"weight_kg": 70, "height_cm": 176, "birth_year": YEAR - 25, "sex": "male"}
BASES = {
    "squat_side": "coach_squat_side",  # 6 complete reps
    "bench_side": "coach_bench_side",  # 6
    "deadlift": "cat_deadlift_bar_away",  # 3
}


def code(response) -> tuple[int, str]:
    return response.status_code, response.json()["error"]["code"]


@pytest.fixture
def user(api, app):
    app.state.settings.daily_limit = 20
    api.sign_in()
    api.accept_terms()
    return api


def save(api, profile=MAN):
    assert api.client.post("/api/profile", json=profile).status_code == 204


def analyzed(api, exercise="squat_side", n=0, base=None) -> dict:
    points = series(n, base or BASES[exercise])
    answer = api.analyze(points, exercise).json()
    assert answer["status"] == "recognized", answer
    return answer["report"]


def put(api, entry, kilos):
    return api.client.post(f"/api/history/{entry}/load", json={"load_kg": kilos})


def loaded(api, entry, kilos) -> dict:
    response = put(api, entry, kilos)
    assert response.status_code == 200, response.text
    return response.json()


def ranks(api) -> dict:
    return api.client.get("/api/ranks").json()


def lift(api, exercise="squat_side") -> dict:
    return next(x for x in ranks(api)["lifts"] if x["exercise"] == exercise)


def stored(url, entry) -> dict:
    with db.connect(url) as conn:
        return conn.execute(
            "SELECT load_kg, strength_kg, reference_kg FROM history WHERE id = %s",
            (entry,),
        ).fetchone()


def move(url, entry, moment):
    with db.connect(url) as conn:
        conn.execute(
            "UPDATE history SET created_at = %s WHERE id = %s", (moment, entry)
        )


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/api/profile"),
        ("POST", "/api/profile"),
        ("GET", "/api/ranks"),
        ("POST", "/api/history/nope/load"),
    ],
)
def test_everything_needs_a_session(api, method, path):
    assert code(api.client.request(method, path, json={})) == (401, "session")


def test_profile_is_saved_replaced_and_deleted(user, database_url):
    assert user.client.get("/api/profile").json() == EMPTY
    save(user)
    assert user.client.get("/api/profile").json() == MAN
    rounded = {**EMPTY, "weight_kg": 78.46, "height_cm": 99.96}
    save(user, rounded)  # rounded to the column before the range check
    assert user.client.get("/api/profile").json() == {
        **EMPTY,
        "weight_kg": 78.5,
        "height_cm": 100,
    }
    other = Api(user.app)
    other.sign_in("otra@example.com")
    assert other.client.get("/api/profile").json() == EMPTY
    save(user, EMPTY)
    with db.connect(database_url) as conn:
        assert conn.execute("SELECT * FROM profiles").fetchall() == []


@pytest.mark.parametrize(
    "limit",
    [
        {"weight_kg": 30}, {"weight_kg": 300}, {"height_cm": 100},
        {"height_cm": 250}, {"birth_year": 1900}, {"birth_year": YEAR},
        {"sex": "female"},
    ],
)  # fmt: skip
def test_profile_limits_are_valid(user, limit):
    save(user, {**MAN, **limit})


@pytest.mark.parametrize(
    "wrong",
    [
        {"weight_kg": 29.9}, {"weight_kg": 300.1}, {"weight_kg": True},
        {"weight_kg": "70"}, {"weight_kg": float("nan")},
        {"weight_kg": float("inf")}, {"weight_kg": 10**400},
        {"height_cm": 99.9}, {"height_cm": 250.1}, {"height_cm": []},
        {"birth_year": 1899}, {"birth_year": YEAR + 1},
        {"birth_year": 1994.5}, {"birth_year": "1994"}, {"birth_year": False},
        {"sex": "other"}, {"sex": 1}, {"sex": ["male"]}, {"name": "Ana"},
    ],
)  # fmt: skip
def test_invalid_profile(user, wrong):
    save(user)
    body = json.dumps({**MAN, **wrong})
    json_type = {"Content-Type": "application/json"}
    response = user.client.post("/api/profile", content=body, headers=json_type)
    assert code(response) == (400, "profile")
    assert user.client.get("/api/profile").json() == MAN


def test_profile_needs_every_field(user):
    for body in ({}, {k: v for k, v in MAN.items() if k != "sex"}):
        response = user.client.post("/api/profile", json=body)
        assert code(response) == (400, "profile")


def test_kilos_and_the_rank_of_a_set(user, database_url):
    save(user)
    report = analyzed(user)
    assert report["full_reps"] == 6
    assert user.client.get("/api/history").json()[0]["load_kg"] is None

    first = loaded(user, report["id"], 100)
    assert first["before"] is None
    expected = reference("squat_side", "male", 70, 25)
    after = first["after"]
    assert after["strength_kg"] == estimate_max(100, 6) == 112.5
    assert after["reference_kg"] == expected == 170
    assert (after["id"], after["division"]) == ("amber", 2)
    assert user.client.get("/api/history").json()[0]["load_kg"] == 100

    # A worse set does not move the rank of the season.
    worse = analyzed(user, n=1)
    same = loaded(user, worse["id"], 80)
    assert (same["before"], same["after"]) == (after, after)
    assert same["season"] == {"name": season(NOW)[0], "current": True}

    # Correcting replaces, and a lower figure is not a first placement.
    corrected = loaded(user, report["id"], 90)
    assert corrected["before"] == after
    assert corrected["after"]["strength_kg"] == estimate_max(90, 6)
    assert lift(user)["current"] == corrected["after"] == lift(user)["best"]

    loaded(user, report["id"], 78.504)
    assert float(stored(database_url, report["id"])["load_kg"]) == 78.5

    removed = loaded(user, report["id"], None)
    assert removed["after"]["strength_kg"] == estimate_max(80, 6)
    assert stored(database_url, report["id"]) == dict.fromkeys(
        ("load_kg", "strength_kg", "reference_kg")
    )
    assert loaded(user, worse["id"], None)["after"] is None


def test_removing_kilos_needs_no_profile(user):
    save(user)
    entry = analyzed(user)["id"]
    loaded(user, entry, 100)
    save(user, EMPTY)
    assert loaded(user, entry, None)["after"] is None


def test_the_profile_of_later_does_not_move_a_set(user):
    save(user)
    entry = analyzed(user)["id"]
    after = loaded(user, entry, 100)["after"]
    save(user, {**MAN, "weight_kg": 140, "sex": "female"})
    assert lift(user)["current"] == after
    # Correcting the kilos takes the profile of now.
    again = loaded(user, entry, 100)["after"]
    assert again["reference_kg"] == reference("squat_side", "female", 140, 25)


def test_a_profile_change_alone_is_not_a_climb(user):
    save(user)
    entry = analyzed(user)["id"]
    loaded(user, entry, 100)
    save(user, {**MAN, "weight_kg": 60})
    same = loaded(user, entry, 100)
    assert same["before"] == same["after"]
    lower = loaded(user, entry, 90)
    assert lower["before"] == same["after"]
    assert lower["after"]["strength_kg"] < lower["before"]["strength_kg"]


def test_saving_needs_the_current_terms(user, database_url):
    save(user)
    entry = analyzed(user)["id"]
    loaded(user, entry, 100)
    with db.connect(database_url) as conn:
        conn.execute("UPDATE users SET terms_version = '2027-01-01'")
    for response in (
        user.client.post("/api/profile", json=MAN),
        put(user, entry, 100),
    ):
        assert code(response) == (403, "terms")
        assert "guardar estos datos" in response.json()["error"]["message"]
    # Invalid bodies come first, and deleting never needs the terms.
    assert code(put(user, entry, -1)) == (400, "load")
    assert code(user.client.post("/api/profile", json={})) == (400, "profile")
    save(user, EMPTY)
    assert loaded(user, entry, None)["after"] is None
    assert code(put(user, entry, 100)) == (403, "terms")  # before rank_profile


def test_sending_the_same_points_keeps_the_kilos(user, database_url):
    save(user)
    entry = analyzed(user)["id"]
    loaded(user, entry, 100)
    assert analyzed(user)["id"] == entry
    assert stored(database_url, entry)["strength_kg"] == 112.5
    # Read as another exercise, the kilos no longer belong to it.
    with db.connect(database_url) as conn:
        conn.execute(
            "UPDATE history SET report = jsonb_set(report, '{exercise}', '\"deadlift\"')"
        )
    analyzed(user)
    assert stored(database_url, entry)["strength_kg"] is None


def test_load_errors_in_their_order(user, database_url):
    entry = analyzed(user)["id"]
    other = Api(user.app)
    other.sign_in("otra@example.com")
    for wrong in (entry, "not-a-uuid"):
        api = other if wrong == entry else user
        assert code(put(api, wrong, -1)) == (404, "not_found")
    url = f"/api/history/{entry}/load"
    json_type = {"Content-Type": "application/json"}
    for body in (
        b"", b"[]", b"{", b'{"load_kg": 1, "x": 1}', b'{"load_kg": 0}',
        b'{"load_kg": 0.004}', b'{"load_kg": 600.01}', b'{"load_kg": true}',
        b'{"load_kg": "100"}', b'{"load_kg": NaN}', b'{"load_kg": Infinity}',
        b'{"load_kg": 1' + b"0" * 400 + b"}",
    ):  # fmt: skip
        response = user.client.post(url, content=body, headers=json_type)
        assert code(response) == (400, "load"), body[:30]
    assert code(put(user, entry, 100)) == (409, "rank_profile")
    for field in ("weight_kg", "birth_year", "sex"):
        save(user, {**MAN, field: None})
        assert code(put(user, entry, 100)) == (409, "rank_profile")
    save(user, {**MAN, "birth_year": YEAR - 18})
    assert code(put(user, entry, 100)) == (409, "rank_age")
    save(user, {**MAN, "birth_year": YEAR - 19, "height_cm": None})
    assert loaded(user, entry, 600)["after"]["id"] == "ichor"


def test_sets_without_complete_reps(user, database_url):
    save(user)
    none = analyzed(user, "deadlift", base="coach_deadlift")
    assert none["full_reps"] == 0
    assert code(put(user, none["id"], 100)) == (409, "rank_reps")
    curl = analyzed(user, "curl_side", base="coach_curl_three")
    assert curl["full_reps"] is None
    assert code(put(user, curl["id"], 20)) == (409, "rank_reps")
    old = analyzed(user)["id"]  # saved before full_reps existed
    with db.connect(database_url) as conn:
        conn.execute("UPDATE history SET report = report - 'full_reps'")
    assert code(put(user, old, 100)) == (409, "rank_reps")
    assert len(user.client.get("/api/history").json()) == 3


def test_a_past_season_stays_only_in_best(user, database_url):
    save(user)
    entry = analyzed(user)["id"]
    after = loaded(user, entry, 100)["after"]
    _, start, _ = season(datetime.now(ARGENTINA))
    move(database_url, entry, start - timedelta(minutes=30))  # still last season
    assert lift(user)["current"] is None
    assert lift(user)["best"] == after

    # Each set counts in its own season.
    past = loaded(user, entry, 100)["season"]
    previous = season(start - timedelta(minutes=30))[0]
    assert past == {"name": previous, "current": False}
    new = analyzed(user, n=1)["id"]
    assert loaded(user, new, 80)["before"] is None
    assert loaded(user, entry, 60)["before"] == after
    assert lift(user)["current"]["strength_kg"] == estimate_max(80, 6)
    assert lift(user)["best"]["strength_kg"] == estimate_max(80, 6)


def test_ranks(user):
    found = ranks(user)
    assert [r["name"] for r in found["ladder"]][::8] == ["Hierro", "Ícor"]
    name, _, end = season(datetime.now(ARGENTINA))
    last_day = (end - timedelta(days=1)).date().isoformat()
    assert found["season"] == {"name": name, "ends_on": last_day}
    assert found["missing"] == ["weight_kg", "birth_year", "sex"]
    assert found["adult"] is False and found["overall"] is None
    assert [x["exercise"] for x in found["lifts"]] == list(BASES)
    assert found["lifts"][1]["name"] == "Press de banca"
    assert found["lifts"][1]["current"] is None

    save(user, {**MAN, "birth_year": YEAR - 18})
    assert (ranks(user)["missing"], ranks(user)["adult"]) == ([], False)
    save(user)
    assert ranks(user)["adult"] is True

    percentages = []
    for exercise in BASES:
        assert ranks(user)["overall"] is None
        after = loaded(user, analyzed(user, exercise)["id"], 100)["after"]
        percentages.append(100 * after["strength_kg"] / after["reference_kg"])
    overall = ranks(user)["overall"]
    mean = sum(percentages) / 3
    assert 70 <= mean < 80  # squat 66, bench 102, deadlift 53
    assert (overall["id"], overall["division"]) == ("orichalcum", 3)
    assert (overall["strength_kg"], overall["reference_kg"]) == (None, None)
    assert overall["next"]["missing_kg"] is None


def test_export_and_deleting_the_account(user, database_url):
    assert user.client.get("/api/account/export").json()["profile"] == EMPTY
    save(user)
    loaded(user, analyzed(user)["id"], 100)
    data = user.client.get("/api/account/export").json()
    assert data["profile"] == MAN
    entry = data["history"][0]
    assert entry["load_kg"] == 100
    assert (entry["strength_kg"], entry["reference_kg"]) == (112.5, 170)
    assert "strength_kg" not in user.client.get("/api/history").json()[0]
    assert user.client.delete("/api/account").status_code == 204
    with db.connect(database_url) as conn:
        assert conn.execute("SELECT * FROM profiles").fetchall() == []
