#!/usr/bin/env python3
"""Stream-convert an Android sparse image (0xed26ff3a) to a raw image.

Used to inspect the stock X625D firmware offline with debugfs. Reads the
sparse file in fixed-size chunks and writes the raw image sequentially, so it
uses very little memory even for multi-GB images.
"""
import argparse
import struct
import sys

SPARSE_MAGIC = 0xED26FF3A
CHUNK_RAW = 0xCAC1
CHUNK_FILL = 0xCAC2
CHUNK_DONT_CARE = 0xCAC3
CHUNK_CRC32 = 0xCAC4


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--allow-trailing", action="store_true",
                    help="ignore sparse chunks after total_blks is reached")
    args = ap.parse_args()

    with open(args.src, "rb") as src, open(args.dst, "wb") as dst:
        hdr = src.read(28)
        if len(hdr) != 28:
            print("short sparse header", file=sys.stderr)
            return 1
        (magic, major, minor, file_hdr_sz, chunk_hdr_sz, blk_sz,
         total_blks, total_chunks, checksum) = struct.unpack("<IHHHHIIII", hdr)
        if magic != SPARSE_MAGIC:
            print(f"bad sparse magic: {magic:#x}", file=sys.stderr)
            return 1
        if major != 1 or file_hdr_sz < 28 or chunk_hdr_sz < 12:
            print("unsupported sparse version/header", file=sys.stderr)
            return 1
        if src.read(file_hdr_sz - 28):
            pass
        written_blks = 0
        zero = bytes(blk_sz)
        for i in range(total_chunks):
            ch = src.read(chunk_hdr_sz)
            if len(ch) != chunk_hdr_sz:
                print(f"short chunk header at chunk {i}", file=sys.stderr)
                return 1
            ctype, reserved, chunk_sz, total_sz = struct.unpack_from("<HHII", ch, 0)
            payload_sz = total_sz - chunk_hdr_sz
            if ctype == CHUNK_RAW:
                remaining = chunk_sz * blk_sz
                if payload_sz != remaining:
                    print(f"raw chunk {i} size mismatch {payload_sz} != {remaining}", file=sys.stderr)
                    return 1
                while remaining:
                    buf = src.read(min(1 << 20, remaining))
                    if not buf:
                        print(f"unexpected EOF in raw chunk {i}", file=sys.stderr)
                        return 1
                    dst.write(buf)
                    remaining -= len(buf)
                written_blks += chunk_sz
            elif ctype == CHUNK_FILL:
                if payload_sz != 4:
                    print(f"fill chunk {i} has payload {payload_sz}", file=sys.stderr)
                    return 1
                fill = src.read(4)
                pat = fill * (min(blk_sz, 1 << 20) // 4)
                remaining = chunk_sz * blk_sz
                while remaining:
                    n = min(len(pat), remaining)
                    dst.write(pat[:n])
                    remaining -= n
                written_blks += chunk_sz
            elif ctype == CHUNK_DONT_CARE:
                if payload_sz != 0:
                    print(f"dont-care chunk {i} has payload {payload_sz}", file=sys.stderr)
                    return 1
                remaining = chunk_sz * blk_sz
                while remaining:
                    n = min(len(zero), remaining)
                    dst.write(zero[:n])
                    remaining -= n
                written_blks += chunk_sz
            elif ctype == CHUNK_CRC32:
                if payload_sz != 4:
                    print(f"crc chunk {i} has payload {payload_sz}", file=sys.stderr)
                    return 1
                src.read(4)
            else:
                print(f"unknown chunk type {ctype:#x} at chunk {i}", file=sys.stderr)
                return 1
            if written_blks > total_blks:
                print("chunks exceed total_blks", file=sys.stderr)
                return 1

        if written_blks != total_blks:
            print(f"wrote {written_blks} blocks, expected {total_blks}", file=sys.stderr)
            return 1
        if not args.allow_trailing:
            trailing = src.read(1)
            if trailing:
                print("warning: trailing bytes after sparse chunks", file=sys.stderr)
        dst.flush()
    print(f"{args.src} -> {args.dst}: {total_blks} blocks x {blk_sz} = {total_blks * blk_sz} bytes")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
