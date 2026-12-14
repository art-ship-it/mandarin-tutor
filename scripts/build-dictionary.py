#!/usr/bin/env python3
"""Builds the offline dictionary that ships inside the app.

Inputs (both public, neither is committed to this repository):

  * CC-CEDICT as JSON, npm package ``cedict-json@1.3.20251213``
    (``package/cedict.json``), licensed CC BY-SA 4.0.
  * Chinese word frequencies, PyPI package ``wordfreq==3.1.1``
    (``wordfreq/data/large_zh.msgpack.gz``), data licensed CC BY-SA 4.0.

Usage:

    npm pack cedict-json@1.3.20251213 && tar xzf cedict-json-*.tgz
    pip download --no-deps wordfreq==3.1.1
    pip install msgpack
    python3 -I scripts/build-dictionary.py \
        --cedict package/cedict.json \
        --wordfreq wordfreq-3.1.1-py3-none-any.whl \
        --output MandarinTutor/Resources/Dictionary/Dictionary.sqlite

The output is deterministic for the same inputs.
"""

import argparse
import gzip
import json
import os
import re
import sqlite3
import zipfile
from collections import defaultdict

SCHEMA_VERSION = 1
UNRANKED = 10_000_000

# Most common modern reading of characters with several readings. CC-CEDICT
# does not order readings by frequency, so these are chosen by hand.
PREFERRED_READINGS = {
    "行": "xing2", "长": "chang2", "还": "hai2", "得": "de5", "了": "le5",
    "着": "zhe5", "的": "de5", "地": "di4", "都": "dou1", "只": "zhi3",
    "好": "hao3", "和": "he2", "要": "yao4", "看": "kan4", "为": "wei4",
    "重": "zhong4", "乐": "le4", "觉": "jue2", "便": "bian4", "大": "da4",
    "什": "shen2", "么": "me5", "没": "mei2", "个": "ge4", "中": "zhong1",
    "分": "fen1", "发": "fa1", "会": "hui4", "给": "gei3", "过": "guo4",
    "说": "shuo1", "教": "jiao4", "少": "shao3", "干": "gan4", "难": "nan2",
    "相": "xiang1", "当": "dang1", "应": "ying1", "正": "zheng4", "种": "zhong3",
    "数": "shu4", "传": "chuan2", "处": "chu4", "间": "jian1", "空": "kong1",
    "兴": "xing4", "假": "jia3", "朝": "chao2", "长大": "zhang3 da4",
    "东西": "dong1 xi5", "吗": "ma5", "呢": "ne5", "吧": "ba5", "啊": "a5",
    "这": "zhe4", "那": "na4", "哪": "na3", "喝": "he1", "把": "ba3",
    "将": "jiang1", "更": "geng4", "差": "cha4", "参": "can1", "藏": "cang2",
    "调": "diao4", "弹": "tan2", "倒": "dao4", "答": "da2", "担": "dan1",
    "度": "du4", "恶": "e4", "服": "fu2", "冠": "guan1", "观": "guan1",
    "号": "hao4", "划": "hua4", "几": "ji3", "济": "ji4", "系": "xi4",
    "结": "jie2", "解": "jie3", "尽": "jin4", "禁": "jin4", "卷": "juan3",
    "角": "jiao3", "卡": "ka3", "累": "lei4", "量": "liang4", "率": "lv4",
    "论": "lun4", "模": "mo2", "难受": "nan2 shou4", "宁": "ning2",
    "强": "qiang2", "切": "qie4", "曲": "qu3", "散": "san4", "扫": "sao3",
    "色": "se4", "舍": "she3", "盛": "sheng4", "识": "shi2", "似": "si4",
    "宿": "su4", "提": "ti2", "通": "tong1", "吐": "tu3", "鲜": "xian1",
    "血": "xue4", "要求": "yao1 qiu2", "应该": "ying1 gai1", "与": "yu3",
    "载": "zai4", "扎": "zha1", "占": "zhan4", "涨": "zhang3", "转": "zhuan3",
    "作": "zuo4", "背": "bei4", "便宜": "pian2 yi5", "薄": "bao2",
    "车": "che1", "称": "cheng1", "冲": "chong1", "臭": "chou4",
    "创": "chuang4", "打": "da3", "待": "dai4", "单": "dan1", "当然": "dang1 ran2",
    "斗": "dou4", "读": "du2", "肚": "du4", "缝": "feng2", "否": "fou3",
    "佛": "fo2", "革": "ge2", "各": "ge4", "供": "gong1", "勾": "gou1",
    "喊": "han3", "合": "he2", "荷": "he2", "横": "heng2", "红": "hong2",
    "华": "hua2", "化": "hua4", "汗": "han4", "奇": "qi2", "期": "qi1",
}

HAN_RANGES = (
    (0x3400, 0x4DBF), (0x4E00, 0x9FFF), (0xF900, 0xFAFF),
    (0x20000, 0x2EBEF), (0x2F800, 0x2FA1F), (0x30000, 0x323AF),
)

TONE_MARKS = {
    "a": "āáǎà", "e": "ēéěè", "i": "īíǐì",
    "o": "ōóǒò", "u": "ūúǔù", "ü": "ǖǘǚǜ",
}

REFERENCE = re.compile(r"(?:([^\s\[\]|()]+)\|)?([^\s\[\]|()]*)\[([A-Za-z0-9:·, ]+)\]")
MINOR_GLOSS = re.compile(
    r"^(old |archaic |erroneous |unofficial |Japanese |variant of|surname |used in |"
    r"see |\(old\)|\(archaic\)|\(Tw\) variant)",
    re.IGNORECASE,
)


def is_han(character):
    point = ord(character)
    return character == "〇" or any(low <= point <= high for low, high in HAN_RANGES)


def mark_syllable(syllable):
    """``lu:4`` -> ``lǜ``. Unknown shapes are returned unchanged."""
    match = re.fullmatch(r"([A-Za-z:]+)([1-5])", syllable)
    if not match:
        return syllable.replace("u:", "ü").replace("U:", "Ü")
    letters, tone = match.group(1), int(match.group(2))
    letters = letters.replace("u:", "ü").replace("U:", "Ü").replace("v", "ü")
    if tone == 5:
        return letters
    lowered = letters.lower()
    if "a" in lowered:
        index = lowered.index("a")
    elif "e" in lowered:
        index = lowered.index("e")
    elif "ou" in lowered:
        index = lowered.index("o")
    else:
        vowels = [i for i, c in enumerate(lowered) if c in TONE_MARKS]
        if not vowels:
            return letters
        index = vowels[-1]
    marked = TONE_MARKS[lowered[index]][tone - 1]
    if letters[index].isupper():
        marked = marked.upper()
    return letters[:index] + marked + letters[index + 1:]


def mark_pinyin(numbered):
    return " ".join(mark_syllable(part) for part in numbered.split())


def plain_pinyin(numbered):
    text = numbered.lower().replace("u:", "v").replace("ü", "v")
    return re.sub(r"[^a-z]", "", text)


def numbered_key(numbered):
    text = numbered.lower().replace("u:", "v").replace("ü", "v")
    return re.sub(r"[^a-z1-5]", "", text)


def readable_gloss(gloss):
    """Turns ``漢字|汉字[han4 zi4]`` into ``汉字 (hàn zì)``."""
    def replace(match):
        traditional, simplified, pinyin = match.groups()
        word = simplified or traditional or ""
        marked = " ".join(mark_syllable(p) for p in pinyin.replace(",", " ").split())
        return f"{word} ({marked})" if word else marked

    # The prefix comes off first, or the reference pattern would swallow it.
    if gloss.startswith("CL:"):
        words = REFERENCE.sub(replace, gloss[3:].replace(",", ", "))
        return " ".join(f"measure word: {words}".split())
    return " ".join(REFERENCE.sub(replace, gloss).split())


def gloss_keys(glosses):
    """Normalised individual meanings, used to rank exact English matches."""
    keys = []
    for gloss in glosses:
        if gloss.startswith("measure word:"):
            continue
        stripped = re.sub(r"\([^)]*\)", " ", gloss)
        for part in stripped.split(";"):
            part = " ".join(part.lower().split())
            part = re.sub(r"^(to|a|an|the) ", "", part).strip(" .!?")
            if part and len(part) <= 40 and part not in keys:
                keys.append(part)
    return "|" + "|".join(keys) + "|" if keys else ""


def load_frequencies(wheel_path):
    import msgpack

    with zipfile.ZipFile(wheel_path) as wheel:
        raw = gzip.decompress(wheel.read("wordfreq/data/large_zh.msgpack.gz"))
    data = msgpack.unpackb(raw, raw=False)
    if data[0] != {"format": "cB", "version": 1}:
        raise SystemExit("Unexpected wordfreq data format")
    words = {}
    characters = defaultdict(float)
    for centibels, bucket in enumerate(data[1:]):
        frequency = 10 ** (-centibels / 100)
        for word in bucket:
            words[word] = frequency
            for character in word:
                if is_han(character):
                    characters[character] += frequency
    return words, characters


def ranking(frequencies):
    ordered = sorted(frequencies, key=lambda key: (-frequencies[key], key))
    return {key: position + 1 for position, key in enumerate(ordered)}


def reading_score(entry):
    """Higher is a better default reading for a headword."""
    preferred = PREFERRED_READINGS.get(entry["simplified"])
    is_preferred = preferred is not None and entry["numbered"].lower() == preferred
    major = [g for g in entry["glosses"] if not MINOR_GLOSS.match(g)]
    proper = entry["numbered"][:1].isupper()
    return (is_preferred, bool(major), not proper, len(major), -len(entry["numbered"]))


def load_entries(path):
    with open(path, encoding="utf-8") as handle:
        source = json.load(handle)

    merged = {}
    for item in source:
        simplified = item["simplified"]
        if not any(is_han(c) for c in simplified):
            continue
        if len(simplified) == 1 and not is_han(simplified):
            continue
        numbered = " ".join(item["pinyin"].split())
        glosses = [readable_gloss(g) for g in item["english"] if g.strip()]
        if not glosses:
            continue
        key = (simplified, numbered)
        entry = merged.get(key)
        if entry is None:
            entry = merged[key] = {
                "simplified": simplified,
                "numbered": numbered,
                "traditional": [],
                "glosses": [],
                "weight": [],
            }
        major = sum(1 for g in glosses if not MINOR_GLOSS.match(g))
        entry["traditional"].append((major, item["traditional"]))
        # Meanings of the more substantial traditional form come first.
        entry["weight"].append((major, glosses))

    entries = []
    for entry in merged.values():
        entry["traditional"].sort(key=lambda pair: -pair[0])
        entry["weight"].sort(key=lambda pair: -pair[0])
        for _, glosses in entry["weight"]:
            for gloss in glosses:
                if gloss not in entry["glosses"]:
                    entry["glosses"].append(gloss)
        entry["traditional"] = entry["traditional"][0][1]
        entry["glosses"].sort(key=lambda g: bool(MINOR_GLOSS.match(g)))
        del entry["weight"]
        entries.append(entry)
    return entries


def build(cedict_path, wheel_path, output_path):
    word_frequencies, character_frequencies = load_frequencies(wheel_path)
    word_rank = ranking(word_frequencies)
    character_rank = ranking(character_frequencies)
    entries = load_entries(cedict_path)

    by_headword = defaultdict(list)
    for entry in entries:
        by_headword[entry["simplified"]].append(entry)
    for group in by_headword.values():
        best = max(group, key=reading_score)
        for entry in group:
            entry["primary"] = 1 if entry is best else 0

    for entry in entries:
        headword = entry["simplified"]
        entry["rank"] = word_rank.get(headword, UNRANKED)
        usable = any(
            not MINOR_GLOSS.match(g) and not g.startswith("measure word:")
            for g in entry["glosses"]
        )
        entry["study"] = int(bool(entry["primary"] and usable
                                  and all(is_han(c) for c in headword)))

    entries.sort(key=lambda e: (e["rank"], len(e["simplified"]), e["simplified"],
                                -e["primary"], e["numbered"]))

    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    if os.path.exists(output_path):
        os.remove(output_path)
    database = sqlite3.connect(output_path)
    database.executescript(
        """
        PRAGMA page_size = 4096;
        PRAGMA journal_mode = OFF;
        CREATE TABLE entries (
            id INTEGER PRIMARY KEY,
            simplified TEXT NOT NULL,
            traditional TEXT NOT NULL,
            pinyin TEXT NOT NULL,
            pinyin_plain TEXT NOT NULL,
            pinyin_numbered TEXT NOT NULL,
            meanings TEXT NOT NULL,
            gloss_keys TEXT NOT NULL,
            length INTEGER NOT NULL,
            rank INTEGER NOT NULL,
            is_primary INTEGER NOT NULL,
            study INTEGER NOT NULL
        );
        CREATE TABLE characters (
            character TEXT PRIMARY KEY,
            position INTEGER NOT NULL,
            entry_id INTEGER NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """
    )

    primary_character = {}
    for identifier, entry in enumerate(entries, start=1):
        headword = entry["simplified"]
        database.execute(
            "INSERT INTO entries VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                identifier, headword, entry["traditional"],
                mark_pinyin(entry["numbered"]), plain_pinyin(entry["numbered"]),
                numbered_key(entry["numbered"]), "\n".join(entry["glosses"]),
                gloss_keys(entry["glosses"]), len(headword), entry["rank"],
                entry["primary"], entry["study"],
            ),
        )
        if len(headword) == 1 and entry["primary"]:
            primary_character[headword] = identifier

    ordered = sorted(
        primary_character,
        key=lambda c: (character_rank.get(c, UNRANKED), ord(c)),
    )
    database.executemany(
        "INSERT INTO characters VALUES (?,?,?)",
        [(c, position, primary_character[c]) for position, c in enumerate(ordered, start=1)],
    )
    database.executescript(
        """
        CREATE INDEX entries_simplified ON entries (simplified);
        CREATE INDEX entries_traditional ON entries (traditional);
        CREATE INDEX entries_pinyin ON entries (pinyin_plain);
        CREATE INDEX entries_study ON entries (study, id);
        CREATE INDEX characters_position ON characters (position);
        """
    )
    database.executemany(
        "INSERT INTO metadata VALUES (?,?)",
        [
            ("schema_version", str(SCHEMA_VERSION)),
            ("entry_count", str(len(entries))),
            ("character_count", str(len(ordered))),
            ("sources", "CC-CEDICT via cedict-json 1.3.20251213; wordfreq 3.1.1 (large_zh)"),
            ("licence", "CC BY-SA 4.0"),
        ],
    )
    database.commit()
    database.execute("VACUUM")
    database.close()
    print(f"{len(entries)} entries, {len(ordered)} characters -> {output_path} "
          f"({os.path.getsize(output_path) / 1_048_576:.1f} MiB)")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--cedict", required=True)
    parser.add_argument("--wordfreq", required=True)
    parser.add_argument("--output", required=True)
    arguments = parser.parse_args()
    build(arguments.cedict, arguments.wordfreq, arguments.output)


if __name__ == "__main__":
    main()
