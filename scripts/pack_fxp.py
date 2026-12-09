#!/usr/bin/env python3
"""Build one .exe station package (FXPK / fxp1) per station.

Ported from the Fanren packer (xiuxian_huoyi_stations_20261130/
batch1/pack_fxp.py) with the Huoyi loader's shared station-row
validation mirrored in Python: rows must pass the same rules as
lib/exe_plugin_stations.dart validateExeStationRow(strictTemplate:
true) BEFORE packing, so a hand-written minimal spec can never
produce a package the loader would reject on a real device (the
onewk missing-file lesson).

Layout: [magic 4B "FXPK"][formatVersion uint16 LE][headerLen uint32 LE]
        [header JSON UTF-8][payload bytes concatenated][sha256 trailer 32B]
Header: {formatVersion, pluginId, name, version, createdAt, stations[rows],
         payloads[{type,name,offset,length,sha256}], signature: null}
Offsets are absolute (from file start). Trailer = sha256 of all prior bytes.

Usage: pack_fxp.py <spec.json>
Spec: {pluginId, name, version, createdAt, out, stations: [rows],
       payload_files: [{type, name, path}]}
"""
import hashlib
import json
import struct
import sys

MAGIC = b"FXPK"
FORMAT_VERSION = 1

TEMPLATE_KEYS = [
    "id", "kind", "name", "zone", "file",
    "contentType", "adult", "sort", "homeUrl", "ext",
]
ZONES_OK = {"video", "drama"}
ZONES_LEGACY = {"novel", "comic", "audio"}
KINDS_OK = {"pyImport", "jarImport"}


def _text(row, key):
    value = row.get(key)
    return "" if value is None else str(value).strip()


def validate_station_row(row):
    """Mirror of validateExeStationRow(strictTemplate: true).

    Raises ValueError with the same Chinese reason the loader
    would produce; packing refuses the whole spec on any bad row.
    """
    if not isinstance(row, dict):
        raise ValueError("站行不是对象，整包拒装")
    sid = _text(row, "id")
    if not sid:
        raise ValueError("站行缺少 id 字段，整包拒装")
    kind = _text(row, "kind")
    if kind not in KINDS_OK:
        raise ValueError(
            "站 %s 的 kind 不支持：%s" % (sid, kind if kind else "（空）"))
    if not _text(row, "name"):
        raise ValueError("站 %s 缺少名称字段，整包拒装" % sid)
    zone = _text(row, "zone")
    if not zone:
        raise ValueError("站 %s 缺少 zone 字段，整包拒装" % sid)
    if zone in ZONES_LEGACY:
        raise ValueError(
            "站 %s 是小说/漫画/听书站（zone=%s）：这类站走老源格式导入、"
            "不做 .exe 插件包" % (sid, zone))
    if zone not in ZONES_OK:
        raise ValueError(
            "站 %s 的 zone 不支持：%s（.exe 只收影视/短剧站）" % (sid, zone))
    if not _text(row, "contentType"):
        raise ValueError("站 %s 缺少 contentType 字段，整包拒装" % sid)
    if kind == "pyImport":
        if not _text(row, "file"):
            raise ValueError("站 %s 缺少文件字段" % sid)
    else:
        if not _text(row, "jarFile"):
            raise ValueError("站 %s 缺少 jar 文件字段" % sid)
        if not _text(row, "className"):
            raise ValueError("站 %s 缺少 className 字段" % sid)
    for key in TEMPLATE_KEYS:
        if key == "file" and kind == "jarImport":
            continue
        if key not in row:
            raise ValueError(
                "站 %s 站行不完整：缺少 %s 字段（10 键模板）" % (sid, key))
    return row


def validate_payload_refs(stations, payload_names):
    """Every row's payload file must actually be in the package."""
    for row in stations:
        kind = _text(row, "kind")
        ref = _text(row, "file") if kind == "pyImport" else _text(row, "jarFile")
        if ref and ref not in payload_names:
            raise ValueError(
                "站 %s 引用的载荷 %s 不在打包清单里" % (_text(row, "id"), ref))


def build(plugin_id, name, version, stations, payload_blobs, created_at):
    """payload_blobs: list of (type, name, bytes). Returns .exe bytes."""
    header = {
        "formatVersion": FORMAT_VERSION,
        "pluginId": plugin_id,
        "name": name,
        "version": version,
        "createdAt": created_at,
        "stations": stations,
        "payloads": [],
        "signature": None,
    }
    # First pass to size the header: offsets depend on header length, and the
    # header contains the offsets -> iterate until stable.
    offset = 0
    header_bytes = b""
    for _ in range(8):
        header_bytes = json.dumps(header, ensure_ascii=False).encode("utf-8")
        base = 4 + 2 + 4 + len(header_bytes)
        pos = base
        payloads_meta = []
        for ptype, pname, blob in payload_blobs:
            payloads_meta.append({
                "type": ptype,
                "name": pname,
                "offset": pos,
                "length": len(blob),
                "sha256": hashlib.sha256(blob).hexdigest(),
            })
            pos += len(blob)
        if header["payloads"] == payloads_meta and offset == base:
            break
        header["payloads"] = payloads_meta
        offset = base
    body = MAGIC + struct.pack("<HI", FORMAT_VERSION, len(header_bytes))
    body += header_bytes
    for _, _, blob in payload_blobs:
        body += blob
    trailer = hashlib.sha256(body).digest()
    return body + trailer


def main():
    spec = json.load(open(sys.argv[1], encoding="utf-8"))
    stations = [validate_station_row(r) for r in spec["stations"]]
    blobs = []
    for p in spec["payload_files"]:
        with open(p["path"], "rb") as fh:
            blobs.append((p["type"], p["name"], fh.read()))
    validate_payload_refs(stations, {name for _, name, _ in blobs})
    data = build(spec["pluginId"], spec["name"], spec["version"],
                 stations, blobs, spec["createdAt"])
    with open(spec["out"], "wb") as fh:
        fh.write(data)
    print(json.dumps({
        "out": spec["out"],
        "bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "pluginId": spec["pluginId"],
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
