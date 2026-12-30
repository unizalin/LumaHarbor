#!/usr/bin/env python3
"""Makes the table of the stars that the eye can see, for the star map.

The data comes from Wikidata, which is free for every use (CC0). Nothing about
the user or the photos is sent.

  make-star-table.py download <folder>   asks for one constellation at a time,
                                         then for the bright stars that did not
                                         come with it; parts that are there
                                         already are kept
  make-star-table.py make <folder>       writes stars.csv from the parts

Run it with python3 -I. The app itself never uses the network.
"""
import collections, csv, glob, http.client, math, os, re, sys, time
import urllib.error, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor

V, B, G = "Q4892529", "Q6746395", "Q66659648"
HR = "Q499138"  # The list of about 9,000 bright stars.
DEGREE = "Q28390"
FAINTEST = 6.5
# Novae and Mira variables are listed as bright as they get, which is rare.
MOSTLY_FAINT = {"Q6458", "Q4366498", "Q744691"}
# Supernovae and their remains, clusters, asterisms, nebulae, galaxies and planets.
NOT_STARS = {"Q3937", "Q582000", "Q207436", "Q11387", "Q11276", "Q168845", "Q9262", "Q11282", "Q42372", "Q1054444", "Q22247",
             "Q318", "Q190397", "Q190438", "Q3272595", "Q44559"}
TARGET = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Sources/RawProcessingCore/Resources/stars.csv")
LETTERS = dict(zip(
    "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega".split(),
    "αβγδεζηθικλμνξοπρστυφχψω"))


# The bright stars of a constellation.
BRIGHT = f"?s wdt:P59 wd:CONSTELLATION ; p:P1215 ?a . ?a ps:P1215 ?av ; pq:P1227 wd:{V} . FILTER(?av < 6.6) "


def last(url):
    return url.rsplit("/", 1)[-1]


def rows(path):
    with open(path, encoding="utf8", newline="") as file:
        return list(csv.DictReader(file))


# Download

def complete(text):
    """Whether the answer ends properly. Some stop in the middle without a word."""
    lines = list(csv.reader(text.splitlines()))
    return text.endswith("\n") and "java." not in text and all(len(line) == len(lines[0]) for line in lines)


def answer(query):
    """The answer as text, or `None` where the server stopped early."""
    url = "https://query.wikidata.org/sparql?" + urllib.parse.urlencode({"query": query})
    for attempt in range(5):
        try:
            request = urllib.request.Request(url, headers={"Accept": "text/csv", "User-Agent": "star-table-export/1.0 (command line)"})
            text = urllib.request.urlopen(request, timeout=62).read().decode("utf8")
            return text if complete(text) else None
        except urllib.error.HTTPError as error:
            if error.code in (500, 504):
                return None
            time.sleep(min(int(error.headers.get("Retry-After") or 10), 60))
        except (OSError, ValueError, http.client.HTTPException):
            time.sleep(4 * (attempt + 1))
    return None


def ask(folder, name, query, places=None):
    """One answer in one file. A question about a whole constellation that takes
    too long is asked again for a hundred of its stars at a time. Their numbers
    are in the file of their places."""
    path = f"{folder}/{name}.csv"
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return "kept"
    text = answer(query)
    if text is None and places and os.path.exists(places):
        stars = sorted({last(row["s"]) for row in rows(places)})
        parts = [answer(query.replace(BRIGHT.replace("CONSTELLATION", name.split("-")[0]), f"VALUES ?s {{ {' '.join('wd:' + star for star in stars[i:i + 100])} }} "))
                 for i in range(0, len(stars), 100)]
        if parts and None not in parts:
            text = parts[0] + "".join(part.split("\n", 1)[1] for part in parts[1:])
    if text is None:
        return "FAILED"
    with open(path + ".part", "w", encoding="utf8", newline="") as file:
        file.write(text)
    os.rename(path + ".part", path)
    return "ok"


def download(folder):
    os.makedirs(folder, exist_ok=True)
    print(ask(folder, "constellations", """SELECT DISTINCT ?c ?short ?en ?zhtw ?zh WHERE { VALUES ?kind { wd:Q8928 wd:Q4193029 } ?c wdt:P31 ?kind .
        OPTIONAL { ?c wdt:P1813 ?short } OPTIONAL { ?c rdfs:label ?en FILTER(lang(?en)="en") }
        OPTIONAL { ?c rdfs:label ?zhtw FILTER(lang(?zhtw)="zh-tw") } OPTIONAL { ?c rdfs:label ?zh FILTER(lang(?zh)="zh") } }"""))

    def one(group, base, places=None):
        parts = {
            "place": f"SELECT DISTINCT ?s ?ra ?ru ?dec ?du ?rr ?dr WHERE {{ {base} ?s p:P6257 ?x ; p:P6258 ?y . "
                     "?x psv:P6257 ?xv ; wikibase:rank ?rr . ?xv wikibase:quantityAmount ?ra ; wikibase:quantityUnit ?ru . "
                     "?y psv:P6258 ?yv ; wikibase:rank ?dr . ?yv wikibase:quantityAmount ?dec ; wikibase:quantityUnit ?du }",
            "light": f"SELECT DISTINCT ?s ?f ?v ?rank WHERE {{ {base} ?s p:P1215 ?m . VALUES ?f {{ wd:{V} wd:{B}{'' if places else f' wd:{G}'} }} "
                     "?m pq:P1227 ?f ; ps:P1215 ?v ; wikibase:rank ?rank }",
            "code": f"SELECT DISTINCT ?s ?code ?cat WHERE {{ {base} ?s p:P528 ?k . ?k ps:P528 ?code . OPTIONAL {{ ?k pq:P972 ?cat }} }}",
            "name": f"SELECT DISTINCT ?s ?l (lang(?l) AS ?g) WHERE {{ {base} ?s rdfs:label ?l "
                    'FILTER(lang(?l) IN ("en","zh","zh-tw","zh-hant","zh-hans","ja")) }',
            "type": f"SELECT DISTINCT ?s ?kind ?spectral WHERE {{ {base} ?s wdt:P31 ?kind . OPTIONAL {{ ?s wdt:P215 ?spectral }} }}",
        }
        if not places:
            parts["home"] = f"SELECT DISTINCT ?s ?c WHERE {{ {base} ?s wdt:P59 ?c }}"
        print(group, *[ask(folder, f"{group}-{name}", query, places) for name, query in parts.items()], flush=True)

    names = sorted({last(row["c"]) for row in rows(f"{folder}/constellations.csv")})
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(lambda name: one(name, BRIGHT.replace("CONSTELLATION", name), f"{folder}/{name}-place.csv"), names))
    # Stars without a constellation or without a brightness for the eye.
    print(ask(folder, "bright", f"SELECT DISTINCT ?s ?code WHERE {{ ?s p:P528 ?k . ?k pq:P972 wd:{HR} ; ps:P528 ?code }}"))
    known = {last(row["s"]) for name in names for row in rows(f"{folder}/{name}-light.csv")}
    rest = sorted({last(row["s"]) for row in rows(f"{folder}/bright.csv")} - known)
    groups = [rest[i:i + 100] for i in range(0, len(rest), 100)]
    with ThreadPoolExecutor(3) as pool:
        list(pool.map(lambda i: one(f"rest{i}", f"VALUES ?s {{ {' '.join('wd:' + star for star in groups[i])} }} "), range(len(groups))))


# Table

def best(values):
    """The preferred value, or the middle one of several."""
    preferred = [value for is_preferred, value in values if is_preferred] or [value for _, value in values]
    return sorted(preferred)[len(preferred) // 2]


def read(folder):
    short = {}
    for row in rows(f"{folder}/constellations.csv"):
        if re.fullmatch(r"[A-Z][A-Za-z]{2}", row["short"] or ""):
            short[last(row["c"])] = row["short"]
    # Without a brightness for the eye, that of a wide band is the nearest one.
    # These are too bright or too close to another star for the lists. The last
    # one, 13 Vulpeculae, has no brightness there at all.
    by_hand = {"Q1048396": (1.96, 0.04), "Q2310758": (3.05, -0.18), "Q5098139": (4.51, 0.19), "Q4549389": (4.57, None)}
    stars = {}
    for path in sorted(glob.glob(f"{folder}/*-light.csv")):
        constellation = os.path.basename(path)[: -len("-light.csv")]
        light = collections.defaultdict(lambda: collections.defaultdict(list))
        for row in rows(path):
            try:
                light[last(row["s"])][last(row["f"])].append((row["rank"].endswith("PreferredRank"), float(row["v"])))
            except ValueError:
                pass
        place = collections.defaultdict(list)
        for row in rows(f"{folder}/{constellation}-place.csv"):
            if last(row["ru"]) == DEGREE and last(row["du"]) == DEGREE:
                rank = row["rr"].endswith("PreferredRank") + row["dr"].endswith("PreferredRank")
                place[last(row["s"])].append((rank, float(row["ra"]), float(row["dec"])))
        names = collections.defaultdict(list)
        for row in rows(f"{folder}/{constellation}-name.csv"):
            if row["g"] == "en":
                names[last(row["s"])].append(row["l"])
        for row in rows(f"{folder}/{constellation}-code.csv"):
            names[last(row["s"])].append(row["code"])
        kinds = collections.defaultdict(set)
        for row in rows(f"{folder}/{constellation}-type.csv"):
            kinds[last(row["s"])].add(last(row["kind"]))
        homes = {}
        if constellation.startswith("rest"):
            homes = {"Q66476704": "Q10470"}  # Upsilon Carinae
            homes |= {last(row["s"]): last(row["c"]) for row in rows(f"{folder}/{constellation}-home.csv") if last(row["c"]) in short}
        for star, at in place.items():
            values = light[star]
            if star in by_hand:
                v, color = by_hand[star]
                b = None if color is None else v + color
            elif V in values:
                v, b = best(values[V]), best(values[B]) if B in values else None
            elif G in values:
                v, b = best(values[G]), None
            else:
                continue
            if not kinds[star] & NOT_STARS:
                stars[star] = dict(
                    is_faint=bool(kinds[star] & MOSTLY_FAINT), id=star, con=short.get(homes.get(star, constellation), ""), v=v, b=b,
                    place=max(at)[1:], names=names[star])
    return list(stars.values())


def letter(star):
    """The Greek letter, as in "Alpha Lyrae" or "α² Librae", or the
    number of Flamsteed, as in "31 Lyncis"."""
    for name in star["names"]:
        found = re.match(r"(?:\* )?([a-z]+|[α-ω])\.?([0-9¹²³]*)[ _]", name.strip(), re.IGNORECASE)
        if not found:
            continue
        word, number = found.group(1).lower(), found.group(2).translate(str.maketrans("¹²³", "123")).lstrip("0")
        if word in LETTERS.values():
            return word + number
        if word in LETTERS:
            return LETTERS[word] + number
    if star["id"] == "Q12166":  # Antares, only listed with its name.
        return "α"
    for name in star["names"]:
        found = re.match(r"(?:\* )?([0-9]{1,3}) (?:[A-Z][a-z]+ ?)+$", name.strip())
        if found:
            return found.group(1)
    return ""


def numbers(entry):
    """Every single star has a number of its own, and a system of stars has none."""
    return {name for name in entry["names"] if re.match(r"HD \d", name)}


def is_same(star, other):
    """Whether two entries are the same star or a system and its main star, and
    not two stars of their own."""
    both = numbers(star), numbers(other)
    return bool(both[0] & both[1]) or not all(both)


def direction(place):
    a, d = map(math.radians, place)
    return math.cos(d) * math.cos(a), math.cos(d) * math.sin(a), math.sin(d)


def joined(stars):
    """Stars closer together than the eye can see are one point of light."""
    stars = sorted(stars, key=lambda s: (s["v"], s["id"]))
    limit, cells, result = math.radians(75 / 3600), collections.defaultdict(list), []
    for star in stars:
        at = direction(star["place"])
        cell = tuple(int(math.floor(c * 200)) for c in at)
        near = [other for dx in (-1, 0, 1) for dy in (-1, 0, 1) for dz in (-1, 0, 1)
                for other in cells[(cell[0] + dx, cell[1] + dy, cell[2] + dz)] if math.dist(at, other["at"]) < limit]
        if near:
            same = [part for part in near[0]["parts"] if abs(star["v"] - part["v"]) < 0.06 and is_same(star, part)]
            if not same:
                near[0]["parts"].append(star)
            elif same[0]["b"] is None:
                same[0]["b"] = star["b"]
            near[0]["names"] = near[0]["names"] + star["names"]
        else:
            star = dict(star, at=at, parts=[star])
            cells[cell].append(star)
            result.append(star)
    for star in result:
        parts = star["parts"]
        # A system and its stars can all be in the list. The system is as bright
        # as all of them together.
        light = [10 ** (-0.4 * p["v"]) for p in parts]
        systems = [l for l, p in zip(light, parts) if not numbers(p)]
        if len(parts) > 1 and not (systems and systems[0] > 0.8 * (sum(light) - systems[0])):
            star["v"] = -2.5 * math.log10(sum(light) - sum(systems) or sum(light))
        known = [(l, p["b"] - p["v"]) for l, p in zip(light, parts) if p["b"] is not None]
        star["bv"] = sum(l * c for l, c in known) / sum(l for l, _ in known) if known else None
        star["letter"] = letter(star)
    return result


def make(folder):
    known = joined(read(folder))
    for star in known:
        if star["is_faint"]:
            star["v"] = FAINTEST if star["letter"] else 99
    stars = [star for star in known if star["v"] <= FAINTEST]
    os.makedirs(os.path.dirname(TARGET), exist_ok=True)
    with open(TARGET, "w", encoding="utf8", newline="\n") as file:
        file.write("# Stars down to magnitude 6.5, from Wikidata (CC0), made with Scripts/make-star-table.py\n")
        file.write("# right ascension and declination for 2000 in degrees, V, B-V, constellation, letter\n")
        for star in sorted(stars, key=lambda s: (s["v"], s["place"])):
            color = star["bv"]
            color = f"{color:.2f}" if color is not None and -0.5 < color < 4 else ""
            file.write(f"{star['place'][0]:.4f},{star['place'][1]:.4f},{star['v']:.2f},{color},{star['con']},{star['letter']}\n")
    print(len(stars), "stars,", sum(s["bv"] is None for s in stars), "without a colour,", sum(bool(s["letter"]) for s in stars), "with a letter")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("download", "make"):
        sys.exit(__doc__)
    globals()[sys.argv[1]](sys.argv[2])
