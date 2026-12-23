# The genre list for Artist Sphere, in one place. Run `python tools/genres.py` after editing; it
# writes the same list into the iPhone, Android and web apps.
# Each group's first genre is the broad one: picking it in venue search also finds every genre
# in its group (Firestore allows up to 30 values in that query, so keep groups at 30 or fewer).
# Built from Beatport's and Splice's store categories and Wikipedia's list of electronic genres,
# plus what bars and clubs book live. Old profiles keep working: every genre from the first list
# is still here.
# Copyright (c) 2026 Logan Travis Scott. All rights reserved.
import pathlib

FAMILIES = [
    ("House", ["House", "Deep house", "Tech house", "Afro house", "Progressive house", "Melodic house",
               "Organic house", "Bass house", "Jackin house", "Funky house", "Soulful house", "Chicago house",
               "Acid house", "French house", "Disco house", "Tribal house", "Latin house", "Future house",
               "Tropical house", "Garage house", "Ghetto house", "Lo-fi house", "Hard house", "Electro swing"]),
    ("Techno", ["Techno", "Peak time techno", "Melodic techno", "Hard techno", "Minimal / deep tech",
                "Detroit techno", "Acid techno", "Dub techno", "Industrial techno", "Hypnotic techno",
                "Raw techno", "Schranz"]),
    ("EDM & mainstage", ["EDM", "Big room", "Electro house", "Future rave", "Slap house", "Melbourne bounce",
                         "Eurodance", "Moombahton", "Festival trap"]),
    ("Disco & funk", ["Disco", "Nu disco", "Italo disco", "Boogie", "Funk", "Go-go", "Electro funk"]),
    ("Trance", ["Trance", "Uplifting trance", "Progressive trance", "Psytrance", "Goa trance", "Tech trance",
                "Vocal trance", "Hard trance"]),
    ("Drum & bass", ["Drum & bass", "Liquid DnB", "Jump up", "Neurofunk", "Jungle", "Dancefloor DnB",
                     "Halftime"]),
    ("Bass music", ["Bass music", "Dubstep", "Riddim", "Tearout", "Future bass", "Trap (EDM)", "Midtempo bass",
                    "UK bass", "Wave", "Breakbeat", "Breaks", "140 / deep dubstep", "Footwork", "Jersey club",
                    "Baltimore club"]),
    ("UK garage", ["UK garage", "2-step", "Speed garage", "Bassline", "Grime", "UK funky", "Future garage"]),
    ("Hard dance", ["Hard dance", "Hardstyle", "Rawstyle", "Hardcore", "Gabber", "Frenchcore", "Happy hardcore",
                    "Jumpstyle"]),
    ("Electronic & chill", ["Electronic", "Indie dance", "Electronica", "Electro", "Synthwave", "Downtempo",
                            "Chillout", "Ambient", "Trip hop", "Lo-fi", "Experimental", "IDM"]),
    ("Hip-hop", ["Hip-hop", "Trap", "Drill", "UK drill", "Boom bap", "Old school hip-hop", "East Coast hip-hop",
                 "West Coast hip-hop", "Southern hip-hop", "Crunk", "Bounce", "Hyphy", "Phonk", "Rage", "Pluggnb",
                 "Lo-fi hip-hop", "Conscious hip-hop"]),
    ("R&B & soul", ["R&B", "Contemporary R&B", "Alternative R&B", "Neo soul", "Soul", "Motown",
                    "New jack swing", "Slow jams", "Quiet storm"]),
    ("Latin", ["Latin", "Reggaeton", "Latin trap", "Dembow", "Salsa", "Bachata", "Merengue", "Cumbia", "Banda",
               "Norteño", "Corridos tumbados", "Regional Mexican", "Latin pop", "Guaracha", "Brazilian funk",
               "Samba", "Bossa nova", "Tango", "Latin jazz"]),
    ("African", ["Afrobeats", "Amapiano", "Afrobeat", "Afro tech", "Gqom", "Kwaito", "Afroswing", "Highlife",
                 "Kuduro", "Bongo flava", "Afro pop"]),
    ("Caribbean", ["Caribbean", "Dancehall", "Reggae", "Dub", "Soca", "Calypso", "Zouk", "Kompa",
                   "Lovers rock", "Ska"]),
    ("Pop", ["Pop", "Top 40", "Dance-pop", "Synth-pop", "Electropop", "Indie pop", "K-pop", "Hyperpop",
             "80s", "90s", "2000s"]),
    ("Open format", ["Open format", "Mashups", "Throwbacks", "Wedding & party", "Clean / corporate",
                     "Yacht rock", "Sing-alongs"]),
    ("Rock", ["Rock", "Classic rock", "Indie", "Indie rock", "Alternative", "Hard rock", "Punk", "Pop punk",
              "Post-punk", "Metal", "Grunge", "Emo", "Garage rock", "Southern rock", "Rockabilly",
              "Psychedelic rock", "Cover band hits"]),
    ("Country", ["Country", "Modern country", "Classic country", "Outlaw country", "Country rock",
                 "Americana", "Bluegrass", "Honky-tonk", "Red dirt", "Western swing"]),
    ("Jazz & blues", ["Jazz", "Smooth jazz", "Swing", "Big band", "Bebop", "Jazz fusion", "Nu jazz",
                      "Gypsy jazz", "Blues", "Chicago blues", "Delta blues", "Electric blues"]),
    ("Folk & acoustic", ["Folk", "Acoustic", "Singer-songwriter", "Indie folk", "Celtic & Irish"]),
    ("Gospel & worship", ["Gospel", "Contemporary Christian", "Worship", "Christian hip-hop"]),
    ("Classical", ["Classical", "String quartet", "Solo piano", "Opera", "Film & TV score"]),
    ("World", ["World", "Bhangra", "Bollywood", "Arabic", "Persian", "Turkish", "Greek", "Balkan", "Polka",
               "Klezmer", "Hawaiian"]),
]

OLD = ["Afro house", "Amapiano", "Blues", "Classical", "Country", "Disco", "Drum & bass", "EDM", "Folk", "Funk",
       "Go-go", "Gospel", "Hip-hop", "House", "Indie", "Jazz", "Latin", "Metal", "Open format", "Pop", "Punk",
       "R&B", "Reggae", "Rock", "Soul", "Techno", "Top 40"]

flat = [g for _, gs in FAMILIES for g in gs]
assert len(flat) == len(set(flat)), [g for g in flat if flat.count(g) > 1]
assert all(len(gs) <= 30 for _, gs in FAMILIES)
assert not [g for g in OLD if g not in flat], [g for g in OLD if g not in flat]
assert all(len(g) <= 40 for g in flat)

root = pathlib.Path(__file__).resolve().parent.parent
q = lambda s: '"' + s.replace('"', '\\"') + '"'
HEAD = "Generated by tools/genres.py from the list there; edit that file, not this one."


def body(indent, wrap_family):
    return ",\n".join(indent + wrap_family(name, ", ".join(q(g) for g in gs)) for name, gs in FAMILIES)


swift = f"""// {HEAD}
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.

extension Genres {{
    static let families: [GenreFamily] = [
{body("        ", lambda n, gs: f"GenreFamily(name: {q(n)}, genres: [{gs}])")},
    ]
}}
"""
kotlin = f"""// {HEAD}
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.
package com.loganscott.gigbook.logic

val GENRE_FAMILIES = listOf(
{body("    ", lambda n, gs: f"GenreFamily({q(n)}, listOf({gs}))")},
)
"""
ts = f"""// {HEAD}
// Copyright (c) 2026 Logan Travis Scott. All rights reserved.

export const GENRE_FAMILIES: {{ name: string; genres: string[] }}[] = [
{body("  ", lambda n, gs: f"{{ name: {q(n)}, genres: [{gs}] }}")},
];
"""
(root / "GigBook/Logic/GenreList.swift").write_text(swift, encoding="utf-8")
(root / "ArtistSphereAndroid/app/src/main/java/com/loganscott/gigbook/logic/GenreList.kt").write_text(kotlin, encoding="utf-8")
(root / "ArtistSphereWeb/src/logic/genres.ts").write_text(ts, encoding="utf-8")
print(f"{len(FAMILIES)} groups, {len(flat)} genres")
