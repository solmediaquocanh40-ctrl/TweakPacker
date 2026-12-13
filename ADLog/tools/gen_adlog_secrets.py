#!/usr/bin/env python3
"""Sinh ADLogSecrets.h từ biến môi trường ADLOG_BOT_TOKEN / ADLOG_CHAT_ID.

Chạy trong CI (GitHub Actions) với secret; file sinh ra KHÔNG được commit
(đã có trong .gitignore). Token/chat_id bị tách thành nhiều mảnh, mỗi byte
XOR với khoá chạy (key + vị trí) — ADLog.m chỉ ghép lại lúc gửi.
Thiếu secret: sinh header rỗng (ADLOG_HAS_SECRETS 0), build vẫn thành công
và nút Báo cáo lỗi dùng đường dự phòng chia sẻ/mở Telegram.
Script không bao giờ in token/chat_id ra log.
"""
import os
import random
import sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ADLogSecrets.h")


def fragments(value: str, key: int, parts: int = 4):
    data = value.encode("utf-8")
    # Chia đều thành `parts` mảnh (mảnh cuối nhận phần dư).
    size = max(1, (len(data) + parts - 1) // parts)
    chunks = [data[i:i + size] for i in range(0, len(data), size)] or [b""]
    encoded = []
    pos = 0
    for chunk in chunks:
        enc = bytes(b ^ ((key + pos + i) & 0xFF) for i, b in enumerate(chunk))
        pos += len(chunk)
        encoded.append(enc)
    return encoded


def emit(name: str, chunks) -> str:
    lines = []
    for i, chunk in enumerate(chunks):
        body = ", ".join(str(b) for b in chunk) or "0"
        lines.append(f"static const unsigned char {name}_{i}[] = {{{body}}};")
    ptrs = ", ".join(f"{name}_{i}" for i in range(len(chunks)))
    lens = ", ".join(str(len(c)) for c in chunks)
    lines.append(f"static const unsigned char *const {name}_FRAGMENTS[] = {{{ptrs}}};")
    lines.append(f"static const unsigned int {name}_LENGTHS[] = {{{lens}}};")
    lines.append(f"#define {name}_FRAGMENT_COUNT {len(chunks)}")
    return "\n".join(lines)


def main() -> int:
    token = os.environ.get("ADLOG_BOT_TOKEN", "").strip()
    chat_id = os.environ.get("ADLOG_CHAT_ID", "").strip()
    gh_token = os.environ.get("ADLOG_GH_TOKEN", "").strip()
    if not token or not chat_id:
        with open(OUT, "w", encoding="utf-8") as f:
            f.write("// Sinh tự động trong CI — không commit file này.\n"
                    "// Chưa có secret ADLOG_BOT_TOKEN/ADLOG_CHAT_ID: dùng fallback.\n"
                    "#define ADLOG_HAS_SECRETS 0\n")
        print("ADLog: chua co secret, sinh header rong (fallback chia se/Telegram).")
        return 0
    key = random.SystemRandom().randrange(1, 201)
    header = (
        "// Sinh tự động trong CI từ GitHub Actions secret — KHÔNG commit file này.\n"
        "#define ADLOG_HAS_SECRETS 1\n"
        f"#define ADLOG_XOR_KEY {key}\n"
        + emit("ADLOG_TOKEN", fragments(token, key)) + "\n"
        + emit("ADLOG_CHAT", fragments(chat_id, key)) + "\n"
    )
    if gh_token:
        header += "#define ADLOG_HAS_GH 1\n" + emit("ADLOG_GH", fragments(gh_token, key)) + "\n"
    else:
        header += "#define ADLOG_HAS_GH 0\n"
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(header)
    print("ADLog: da sinh ADLogSecrets.h (token tach manh + XOR).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
