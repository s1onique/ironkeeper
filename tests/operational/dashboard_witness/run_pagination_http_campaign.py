#!/usr/bin/env python3
"""The route-level pagination campaign (PG03-PG17 over actual HTTP).

Unlike `pagination_witness.nim`, which drives the projection functions
directly, this campaign talks to a **serving** instance over TCP and therefore
exercises the request parser, the route, the receipt-admission authority and the
published metadata together.

It asserts refusal *and* the shape of the refusal, because "the server did not
answer 200" is not the property: the property is that an index the roster does
not contain can never be published as if it were served.

Usage:
    run_pagination_http_campaign.py --base http://127.0.0.1:19288 \
        --job job-20260101T000000Z-2048 [--events 2048] [--page-size 50] \
        [--non-diagnostic-job <id>]
"""

import argparse
import json
import sys
import urllib.error
import urllib.request

passed = 0
failed = 0


def witness(ident, statement, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print("%s PASS %s" % (ident, statement))
    else:
        failed += 1
        print("%s FAIL %s%s" % (ident, statement, " [%s]" % detail if detail else ""))


def get(url):
    """One GET, returning (status, parsed-body-or-None, raw-text)."""
    try:
        with urllib.request.urlopen(url, timeout=30) as response:
            raw = response.read().decode("utf-8", "replace")
            try:
                return response.status, json.loads(raw), raw
            except ValueError:
                return response.status, None, raw
    except urllib.error.HTTPError as error:
        raw = error.read().decode("utf-8", "replace")
        try:
            return error.code, json.loads(raw), raw
        except ValueError:
            return error.code, None, raw


CONSERVED_FIELDS = ("index", "lba", "accumulated_power_on_minutes", "sense_key",
                    "asc", "ascq", "reassign_status", "recovered", "unresolved")

# The authoritative type of every conserved field, taken from the producer's own
# vocabulary (the events in `pagination-fixture.json`, composed from the
# diagnostic event projection): counts are integers, exact byte quantities are
# decimal strings, flags are Booleans, and `reassign_status` is a closed-vocabulary
# string. `bool` is a subclass of `int` in Python and `0 == False`, `0 == 0.0`,
# `False == 0` are all true, so `==` cannot establish that two events carry the
# same representation. Exact type identity can.
EVENT_FIELD_TYPES = {
    "index": int,
    "lba": str,
    "accumulated_power_on_minutes": str,
    "sense_key": int,
    "asc": int,
    "ascq": int,
    "reassign_status": str,
    "recovered": bool,
    "unresolved": bool,
}


def load_expected(fixture_path):
    """The expected roster, taken from the INDEPENDENT deterministic fixture.

    Never from the service response. The fixture is the authority the served
    bytes are compared against; deriving the expectation from the answer would
    prove only that the answer agrees with itself, which is the defect this
    oracle exists to remove. The fixture must identify itself as synthetic.
    """
    with open(fixture_path, "r", encoding="utf-8") as handle:
        document = json.load(handle)
    if document.get("synthetic") is not True:
        raise SystemExit("the fixture is not marked synthetic; refusing to use it")
    return document["background_scan"]["events"]


def roster_differences(observed, expected, limit=5):
    """Every event compared field-for-field against the expectation.

    A count-only or type-only comparison is not sufficient: an incorrect LBA
    string, a rounded high LBA or a changed sense tuple all preserve the count
    and the type. The LBA is compared as the exact string it is published as, so
    a value that was rounded through a float no longer matches.

    Presence and representation are established before any value is compared,
    in this order for every mandatory field: present in the expected roster,
    contract type in the expected roster, present in the observed event,
    contract type in the observed event, exact value equality. An oracle that
    omits a mandatory field names no expectation and is refused as input rather
    than read through `dict.get()`; an event that publishes `false` for `0`, or
    `0.0` for `0`, satisfies `==` and is refused here.
    """
    problems = []
    if len(observed) != len(expected):
        problems.append("population %d served, %d expected"
                        % (len(observed), len(expected)))
    for position in range(min(len(observed), len(expected))):
        got, want = observed[position], expected[position]
        for field in CONSERVED_FIELDS:
            contract = EVENT_FIELD_TYPES[field]
            if field not in want:
                problems.append("expected event %d omits mandatory field %s"
                                % (position, field))
            elif type(want[field]) is not contract:
                problems.append("expected event %d %s has type %s, contract "
                                "requires %s" % (position, field,
                                                 type(want[field]).__name__,
                                                 contract.__name__))
            elif field not in got:
                problems.append("event %d lacks %s" % (position, field))
            elif type(got[field]) is not contract:
                problems.append("event %d %s has type %s, contract requires %s"
                                % (position, field, type(got[field]).__name__,
                                   contract.__name__))
            elif got[field] != want[field]:
                problems.append("event %d %s: served %r expected %r"
                                % (position, field, got[field], want[field]))
            if len(problems) >= limit:
                return problems
    return problems


def histogram(events):
    """The sense/ASC/ASCQ histogram, computed from a roster."""
    counts = {}
    for item in events:
        key = (item.get("sense_key"), item.get("asc"), item.get("ascq"))
        counts[key] = counts.get(key, 0) + 1
    return counts


def page_identity_ok(declared_page, block_page, expected_page):
    """Both published page identities must be the page that was requested."""
    return declared_page == expected_page and block_page == expected_page


def page_population_ok(returned, expected_population):
    """The published population must be the population the roster allows."""
    return returned == expected_population


def histogram_differences(served, expected):
    """Compare the served histogram with the one derived from the fixture.

    Two independent facts are checked: the populations agree, and every bucket
    agrees. A roster whose buckets are permuted can keep the population equal
    while misattributing evidence, so population equality alone is not enough.
    """
    served_counts = histogram(served)
    expected_counts = histogram(expected)
    problems = []
    if sum(served_counts.values()) != sum(expected_counts.values()):
        problems.append("histogram population %d served, %d expected"
                        % (sum(served_counts.values()),
                           sum(expected_counts.values())))
    for bucket in sorted(set(served_counts) | set(expected_counts)):
        if served_counts.get(bucket, 0) != expected_counts.get(bucket, 0):
            problems.append("bucket %r served %d expected %d"
                            % (bucket, served_counts.get(bucket, 0),
                               expected_counts.get(bucket, 0)))
    return problems


DISTRIBUTION_BUCKETS = 12
"""The nominal bucket count published by the service (DistributionBuckets).

It is a maximum, not a quota: a domain narrower than this is partitioned into
fewer intervals rather than padded with empty ones.
"""

UNSIGNED_MAX = (1 << 64) - 1


def scaled_boundary(span, buckets, index):
    """floor(index * span / buckets), computed without leaving 64 bits.

    The service scales the quotient and remainder separately so neither product
    can overflow. The independent reader reproduces that exact arithmetic with
    Python integers, which are unbounded, so agreement here is agreement about
    the contract and not a coincidence of word size.
    """
    return (span // buckets) * index + ((span % buckets) * index) // buckets


def independent_partition(lowest, highest):
    """The partition of the inclusive domain [lowest, highest].

    Reproduces the published convention exactly: the count is the nominal bucket
    count capped by the domain width, boundary offsets are floor(i*span/count),
    interval i is [boundary[i], boundary[i+1]-1], and the FINAL interval ends at
    the domain maximum. The last interval therefore cannot be derived as
    boundary[count]-1, which would stop one short of the maximum.
    """
    span = highest - lowest
    count = min(DISTRIBUTION_BUCKETS, max(span, 1))
    intervals = []
    for index in range(count):
        first = lowest + scaled_boundary(span, count, index)
        if index + 1 < count:
            last = lowest + scaled_boundary(span, count, index + 1) - 1
        else:
            last = highest
        intervals.append((first, last))
    return intervals


def unsigned_of(member):
    """The exact unsigned integer value of a fixture member, or None.

    A fixture value is never routed through a float: an address above 2**53
    would silently lose its low bits and land in a different bucket. A boolean
    is not an integer and is refused rather than treated as 0 or 1.
    """
    if isinstance(member, bool):
        return None
    if isinstance(member, int):
        return member if 0 <= member <= UNSIGNED_MAX else None
    if isinstance(member, str) and member.isdigit():
        value = int(member)
        return value if value <= UNSIGNED_MAX else None
    return None


def fixture_values(events, member):
    """The observable values and the unparsed count of one fixture member.

    Both are derived from the fixture, never from the service response. An event
    that does not carry the member contributes nothing; an event that carries an
    unreadable value is counted as unparsed, so absence and corruption stay
    distinct here exactly as they do in the service.
    """
    values = []
    unparsed = 0
    for event in events:
        if not isinstance(event, dict) or member not in event:
            continue
        value = unsigned_of(event[member])
        if value is None:
            unparsed += 1
        else:
            values.append(value)
    return values, unparsed


def independent_distribution(values, unparsed):
    """The distribution an independent reader derives from the fixture."""
    if not values:
        return {"bucket_count": 0, "buckets": [], "observations": 0,
                "unparsed": unparsed, "range_from": None, "range_to": None}
    lowest, highest = min(values), max(values)
    buckets = []
    for first, last in independent_partition(lowest, highest):
        buckets.append((first, last,
                        sum(1 for value in values if first <= value <= last)))
    return {"bucket_count": len(buckets), "buckets": buckets,
            "observations": len(values), "unparsed": unparsed,
            "range_from": lowest, "range_to": highest}


def served_count(value):
    """A published count must be an integer, and a bool is not an integer."""
    return isinstance(value, int) and not isinstance(value, bool)


def distribution_differences(distributions, events, member, labels):
    """Compare the SERVED published distribution with the independent one.

    The comparison is against the expectation computed from the fixture, never
    against a second derivation of the served roster: a histogram recomputed
    from the answer agrees with the answer by construction and proves nothing.
    Mode, bucket count, boundaries, every bucket, the unparsed count and the
    observable total are all checked, because a permuted roster can keep the
    total and the bucket count equal while misattributing evidence.
    """
    (count_member, obs_member, unparsed_member, buckets_member,
     mode_member, from_member, to_member, range_members) = labels
    values, unparsed = fixture_values(events, member)
    expected = independent_distribution(values, unparsed)
    problems = []
    if not isinstance(distributions, dict):
        return ["no distributions document was published"]
    if distributions.get("available") is not True:
        return ["the published distribution is not available"]
    if not served_count(distributions.get(count_member)):
        problems.append("%s is not an integer" % count_member)
    elif distributions[count_member] != expected["bucket_count"]:
        problems.append("%s served %r expected %d"
                        % (count_member, distributions[count_member],
                           expected["bucket_count"]))
    if distributions.get(mode_member) != "observed_range":
        problems.append("%s is %r, not observed_range"
                        % (mode_member, distributions.get(mode_member)))
    if range_members and expected["range_from"] is not None:
        from_key, to_key = range_members
        if distributions.get(from_key) != str(expected["range_from"]):
            problems.append("%s served %r expected %r"
                            % (from_key, distributions.get(from_key),
                               str(expected["range_from"])))
        if distributions.get(to_key) != str(expected["range_to"]):
            problems.append("%s served %r expected %r"
                            % (to_key, distributions.get(to_key),
                               str(expected["range_to"])))
    published = distributions.get(buckets_member)
    if not isinstance(published, list):
        problems.append("%s is not an array" % buckets_member)
    else:
        if len(published) != len(expected["buckets"]):
            problems.append("%s published %d buckets, expected %d"
                            % (buckets_member, len(published),
                               len(expected["buckets"])))
        for position, (first, last, count) in enumerate(expected["buckets"]):
            if position >= len(published):
                break
            bucket = published[position]
            if not isinstance(bucket, dict):
                problems.append("bucket %d is not an object" % position)
                break
            if bucket.get(from_member) != str(first):
                problems.append("bucket %d %s served %r expected %r"
                                % (position, from_member,
                                   bucket.get(from_member), str(first)))
            if bucket.get(to_member) != str(last):
                problems.append("bucket %d %s served %r expected %r"
                                % (position, to_member,
                                   bucket.get(to_member), str(last)))
            if not served_count(bucket.get("count")):
                problems.append("bucket %d count is not an integer" % position)
            elif bucket["count"] != count:
                problems.append("bucket %d count served %r expected %d"
                                % (position, bucket["count"], count))
    if not served_count(distributions.get(obs_member)):
        problems.append("%s is not an integer" % obs_member)
    elif distributions[obs_member] != expected["observations"]:
        problems.append("%s served %r expected %d"
                        % (obs_member, distributions[obs_member],
                           expected["observations"]))
    if distributions.get(unparsed_member) != expected["unparsed"]:
        problems.append("%s served %r expected %d"
                        % (unparsed_member, distributions.get(unparsed_member),
                           expected["unparsed"]))
    return problems


# The published LBA member names, RESOLVED FROM AN ACTUAL SERVED DOCUMENT
# rather than assumed. The spatial count is `bucket_count`; only the
# operating-time distribution names its count `operating_time_bucket_count`.
# Reading `lba_bucket_count` found nothing, which is why PG20 reported "not an
# integer" against a perfectly valid histogram.
LBA_LABELS = ("bucket_count", "lba_observations", "lba_unparsed",
              "lba_buckets", "lba_partition_mode", "from_lba", "to_lba",
              ("lba_range_from", "lba_range_to"))
OPERATING_LABELS = ("operating_time_bucket_count",
                    "operating_time_observations", "operating_time_unparsed",
                    "operating_time_buckets", "operating_time_partition_mode",
                    "from_minutes", "to_minutes", None)


def roster_campaign(base, prefix, events, page_size, expected=None):
    """PG16/PG07/PG01/PG02/PG08/PG09/PG10/PG18 over the whole roster."""
    pages = (events + page_size - 1) // page_size
    roster = []
    identities_ok = True
    counts_ok = True
    transport_ok = True
    values_ok = True
    value_detail = []
    distributions = None
    for page in range(pages):
        status, body, _ = get("%s/events/%d" % (prefix, page))
        if status != 200 or not isinstance(body, dict):
            transport_ok = False
            counts_ok = False
            identities_ok = False
            values_ok = False
            continue
        block = body.get("events") or {}
        # The distributions the SERVICE published on this same document. They
        # are captured here, once, so PG20/PG21 can compare the served buckets
        # against the fixture instead of recomputing a histogram from the
        # served roster (which would agree with the answer by construction).
        if distributions is None and isinstance(body.get("distributions"), dict):
            distributions = body["distributions"]
        expected = expected if expected is not None else None
        served_expected = min(page_size, events - page * page_size)
        if body.get("page") != page or block.get("page") != page:
            identities_ok = False
        if block.get("returned") != served_expected:
            counts_ok = False
        served = block.get("events", [])
        roster.extend(served)
        if expected is not None:
            want = expected[page * page_size:page * page_size + served_expected]
            differences = roster_differences(served, want)
            if differences:
                values_ok = False
                value_detail.extend("page %d: %s" % (page, item)
                                    for item in differences[:2])

    witness("PG16", "all %d pages were retrieved over actual HTTP" % pages,
            transport_ok)
    witness("PG07", "every served page publishes the identity it served",
            identities_ok)
    witness("PG01", "every full page serves exactly %d events" % page_size,
            counts_ok)
    final_expected = events - (pages - 1) * page_size
    witness("PG02", "the final page serves exactly %d events" % final_expected,
            len(roster) == events, "%d served" % len(roster))
    if expected is None:
        # Fail closed. Without an independent fixture no served value can be
        # conserved, so PG18 cannot be established. It must not pass vacuously:
        # `values_ok` defaults to True, which is exactly how a transport-only
        # run could previously report success while proving nothing about the
        # values it served.
        witness("PG18", "PG18 cannot be established without an independent "
                "fixture", False, "no fixture supplied")
    else:
        witness("PG18", "every served event equals the independent expectation "
                "field for field", values_ok, "; ".join(value_detail[:3]))

    indices = [item.get("index") for item in roster]
    witness("PG08", "no event is duplicated across the served pages",
            len(indices) == len(set(indices)),
            "%d unique of %d" % (len(set(indices)), len(indices)))
    witness("PG09", "no event is omitted and the order is the roster order",
            indices == list(range(events)), "%d of %d" % (len(indices), events))
    lba_ok = all(isinstance(item.get("lba"), str) for item in roster)
    witness("PG10", "every served LBA is an exact decimal string", lba_ok)
    return roster, distributions


def oracle_controls(expected, page_size):
    """The fourteen negative controls the strengthened oracle must reject.

    Each control mutates a COPY of the independent expectation and asserts the
    production comparison accepts the exact roster and refuses the mutation, so a
    weakened oracle is detected without touching a served instance. Every check
    below calls the same function the campaign calls.
    """
    import copy

    def reject(mutate):
        candidate = copy.deepcopy(expected)
        mutate(candidate)
        return roster_differences(candidate, expected) != []

    def set_lba(items):
        items[1200]["lba"] = "1"

    def rounded_lba(items):
        items[10]["lba"] = "9007199254740992"

    def duplicate(items):
        items[6] = copy.deepcopy(items[5])

    def missing(items):
        del items[5]

    def sense(items):
        items[7]["sense_key"] = (items[7]["sense_key"] + 1) % 8

    def asc(items):
        items[8]["asc"] = (items[8]["asc"] + 1) % 256

    def ascq(items):
        items[9]["ascq"] = (items[9]["ascq"] + 1) % 256

    def reassign(items):
        items[14]["reassign_status"] = (
            "reassigned" if items[14]["reassign_status"] != "reassigned"
            else "not_reassigned")

    def unresolved(items):
        items[15]["unresolved"] = not items[15]["unresolved"]

    def minutes(items):
        items[16]["accumulated_power_on_minutes"] = "1"

    witness("OC00", "the oracle accepts the exact independent roster",
            roster_differences(expected, expected) == [])
    witness("OC01", "an incorrect LBA string is rejected", reject(set_lba))
    witness("OC02", "a rounded high LBA is rejected", reject(rounded_lba))
    witness("OC03", "a duplicate event is rejected", reject(duplicate))
    witness("OC04", "a missing event is rejected", reject(missing))
    witness("OC05", "a changed sense key is rejected", reject(sense))
    witness("OC06", "a changed ASC is rejected", reject(asc))
    witness("OC07", "a changed ASCQ is rejected", reject(ascq))
    witness("OC08", "a changed reassignment classification is rejected",
            reject(reassign))
    witness("OC09", "a changed unresolved classification is rejected",
            reject(unresolved))
    witness("OC10", "changed operating-time minutes are rejected", reject(minutes))
    witness("OC11", "a wrong returned page identity is rejected",
            not page_identity_ok(1, 1, 2) and page_identity_ok(3, 3, 3))
    final_page = expected[(len(expected) // page_size) * page_size:]
    witness("OC12", "an incorrect final-page length is rejected",
            not page_population_ok(len(final_page) + 1, len(final_page)))
    permuted = copy.deepcopy(expected)
    permuted[0]["sense_key"] = (permuted[0]["sense_key"] + 1) % 8
    witness("OC13", "a histogram population mismatch is rejected",
            histogram_differences(expected[:-1], expected) != [])
    # ---- OC15-OC23: the published-distribution oracle -----------------------
    # Each control is built from the fixture through the SAME independent
    # partition the expectation uses, then mutated. They therefore test whether
    # the oracle can reject a wrong published distribution - the only thing
    # standing between a permuted roster and an accepted histogram.
    def served_lba_document():
        values_lba, unparsed_lba = fixture_values(expected, "lba")
        base = independent_distribution(values_lba, unparsed_lba)
        return {"available": True,
                "bucket_count": base["bucket_count"],
                "lba_partition_mode": "observed_range",
                "lba_range_from": str(base["range_from"]),
                "lba_range_to": str(base["range_to"]),
                "lba_buckets": [{"from_lba": str(first), "to_lba": str(last),
                                 "count": count}
                                for first, last, count in base["buckets"]],
                "lba_observations": base["observations"],
                "lba_unparsed": base["unparsed"]}

    def rejects_distribution(mutate):
        candidate = served_lba_document()
        mutate(candidate)
        return distribution_differences(candidate, expected, "lba",
                                        LBA_LABELS) != []

    def drop_buckets(doc):
        del doc["lba_buckets"]

    def string_bucket_count(doc):
        doc["bucket_count"] = str(doc["bucket_count"])

    def bool_bucket_count(doc):
        doc["bucket_count"] = True

    def string_observations(doc):
        doc["lba_observations"] = str(doc["lba_observations"])

    def permute_counts(doc):
        buckets = doc["lba_buckets"]
        for index in range(1, len(buckets)):
            if buckets[index]["count"] > 0:
                buckets[0]["count"] = buckets[0]["count"] + 1
                buckets[index]["count"] = buckets[index]["count"] - 1
                return

    def metadata_mismatch(doc):
        doc["bucket_count"] = doc["bucket_count"] + 1

    def duplicate_bucket(doc):
        doc["lba_buckets"] = doc["lba_buckets"] + doc["lba_buckets"][:1]

    def shifted_boundary(doc):
        first = int(doc["lba_buckets"][0]["from_lba"])
        doc["lba_buckets"][0]["from_lba"] = str(first + 1)

    witness("OC15", "the oracle accepts the exact independent distribution",
            distribution_differences(served_lba_document(), expected, "lba",
                                     LBA_LABELS) == [])
    witness("OC16", "a missing bucket array is rejected",
            rejects_distribution(drop_buckets))
    witness("OC17", "a string bucket count is rejected",
            rejects_distribution(string_bucket_count))
    witness("OC18", "a boolean bucket count is rejected",
            rejects_distribution(bool_bucket_count))
    witness("OC19", "a string observation total is rejected",
            rejects_distribution(string_observations))
    witness("OC20", "permuted bucket counts with an equal total are rejected",
            rejects_distribution(permute_counts))
    witness("OC21", "a bucket count disagreeing with the array is rejected",
            rejects_distribution(metadata_mismatch))
    witness("OC22", "a bucket array of the wrong length is rejected",
            rejects_distribution(duplicate_bucket))
    witness("OC23", "a shifted boundary with an equal count is rejected",
            rejects_distribution(shifted_boundary))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="")
    parser.add_argument("--job", default="")
    parser.add_argument("--events", type=int, default=2048)
    parser.add_argument("--page-size", type=int, default=50)
    parser.add_argument("--non-diagnostic-job", default="")
    parser.add_argument("--fixture", default="",
                        help="the independent deterministic pagination fixture")
    parser.add_argument("--oracle-controls", action="store_true",
                        help="run the 14 oracle negative controls and exit")
    args = parser.parse_args()

    if args.oracle_controls:
        if not args.fixture:
            raise SystemExit("--oracle-controls requires --fixture")
        oracle_controls(load_expected(args.fixture), args.page_size)
        print("passed: %d" % passed)
        print("failed: %d" % failed)
        return 1 if failed else 0

    if not args.base or not args.job:
        raise SystemExit("--base and --job are required")

    base = args.base.rstrip("/")
    prefix = "%s/api/v1/diagnostics/%s" % (base, args.job)
    pages = (args.events + args.page_size - 1) // args.page_size

    expected = load_expected(args.fixture) if args.fixture else None
    if expected is None:
        print("PG18 NOT_ESTABLISHED no independent fixture was supplied, so the "
              "event values cannot be conserved")
    else:
        witness("PG19", "the fixture is the independent authority for %d events "
                "over %d pages" % (args.events, pages),
                len(expected) == args.events)

    roster, served_distributions = roster_campaign(base, prefix, args.events,
                                                   args.page_size, expected)

    above = sum(1 for item in roster
                if isinstance(item.get("lba"), str) and
                (len(item["lba"]) > 16 or
                 (len(item["lba"]) == 16 and item["lba"] > "9007199254740991")))
    # ---- PG20/PG21 the ACTUAL published distributions ----------------------
    # The service publishes the distributions it computed from the whole roster
    # (diagnostic_view.nim eventDistributions), on the same document that serves
    # the page. Those published buckets are compared against the expectation
    # computed independently from the fixture - never against a histogram
    # re-derived from the served roster, which would agree with the answer by
    # construction and prove nothing.
    for ident, member, labels in (("PG20", "lba", LBA_LABELS),
                                  ("PG21", "accumulated_power_on_minutes",
                                   OPERATING_LABELS)):
        if expected is None:
            witness(ident, "%s cannot be established without an independent "
                    "fixture" % ident, False, "no fixture supplied")
            continue
        problems = distribution_differences(served_distributions, expected,
                                            member, labels)
        witness(ident, "the published %s distribution equals the independent "
                "expectation" % member, problems == [],
                "; ".join(problems[:3]))

    # ---- PG03 a negative index is refused ---------------------------------
    status, body, _ = get("%s/events/-1" % prefix)
    witness("PG03", "a negative page index is refused",
            status == 400 and (body or {}).get("error") == "malformed_page",
            "%d %s" % (status, (body or {}).get("error")))

    # ---- PG04 an out-of-range index is refused ----------------------------
    for ident, page in (("PG04", pages), ("PG04b", 9999)):
        status, body, _ = get("%s/events/%d" % (prefix, page))
        witness(ident, "the out-of-range page %d is refused" % page,
                status == 404 and
                (body or {}).get("error") == "page_out_of_range",
                "%d %s" % (status, (body or {}).get("error")))

    # ---- PG05 a non-numeric index is refused ------------------------------
    number = 0
    for lexeme in ("abc", "1.5", "1x"):
        number += 1
        status, body, _ = get("%s/events/%s" % (prefix, lexeme))
        witness("PG05.%d" % number, "the lexeme [%s] is refused" % lexeme,
                status == 400 and (body or {}).get("error") == "malformed_page",
                "%d" % status)

    # ---- PG06 overflow and ambiguous representations are refused ----------
    number = 0
    for lexeme in ("99999999999999999999", "9223372036854775808", "+2", "01"):
        number += 1
        status, body, _ = get("%s/events/%s" % (prefix, lexeme))
        witness("PG06.%d" % number,
                "the over-wide or non-canonical lexeme [%s] is refused" % lexeme,
                status == 400 and (body or {}).get("error") == "malformed_page",
                "%d" % status)

    # ---- PG12 an unknown job is refused -----------------------------------
    status, body, _ = get("%s/api/v1/diagnostics/job-19000101T000000Z-0000/events/0"
                          % base)
    witness("PG12", "an unknown job is refused",
            status == 404 and (body or {}).get("error") in
            ("no_job", "no_terminal_receipt"),
            "%d %s" % (status, (body or {}).get("error")))

    # ---- PG13 a non-diagnostic job is refused appropriately ---------------
    if args.non_diagnostic_job:
        status, body, _ = get("%s/api/v1/diagnostics/%s/events/0"
                              % (base, args.non_diagnostic_job))
        witness("PG13", "a non-diagnostic job is refused",
                status == 404 and (body or {}).get("error") ==
                "not_a_diagnostic_receipt",
                "%d %s" % (status, (body or {}).get("error")))
    else:
        print("PG13 NOT_ESTABLISHED no non-diagnostic job was supplied")

    # ---- PG14 an invalid receipt cannot establish a page ------------------
    status, body, _ = get("%s/api/v1/diagnostics/job-19000101T000000Z-0001/events/0"
                          % base)
    witness("PG14", "an unknown receipt cannot establish a page",
            status == 404, "%d" % status)

    print("passed: %d" % passed)
    print("failed: %d" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
