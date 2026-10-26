"""Sample subscription for screenshots of the Windows app (same content as the Apple TV demo mode).

Serves a fake Xtream Codes panel on http://127.0.0.1:8765 and writes a ready data folder:
    python tools/demo_server.py <data-folder>
then start FzyTV with FZYTV_DATA=<data-folder>.
"""
import base64
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
from urllib.parse import parse_qs, urlparse

from PIL import Image, ImageDraw, ImageFilter

PORT = 8765
BASE = f"http://127.0.0.1:{PORT}"
SAMPLE = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"  # public test video (Big Buck Bunny, 1080p)
NOW = int(time.time())

live_cats = [("1", "رياضة"), ("2", "أخبار"), ("3", "أفلام"), ("4", "أطفال"), ("5", "وثائقي"), ("6", "منوعات")]
groups = {
    "1": ["رياضة 1 UHD", "رياضة 2 FHD", "رياضة 3 HD", "الملاعب 4K", "رياضة مباشر FHD", "كأس الأبطال HD", "الرياضة العالمية HD", "بطولات SD"],
    "2": ["الأخبار 24 HD", "العالم اليوم FHD", "الاقتصاد HD", "أخبار الخليج HD"],
    "3": ["سينما 1 FHD", "سينما 2 HD", "أفلام الأكشن HD", "كلاسيكيات SD"],
    "4": ["أطفال HD", "كرتون FHD", "عائلتي HD"],
    "5": ["وثائقي FHD", "الطبيعة 4K", "التاريخ HD"],
    "6": ["منوعات HD", "طبخ FHD", "سفر HD"],
}
shows = ["الدوري · الجولة 12", "ملخص الأسبوع", "نشرة المساء", "فيلم السهرة", "برنامج الصباح", "وثائقي: المحيطات", "كرتون", "مباشر من الملعب"]
movie_titles = ["رحلة إلى المجهول", "المدينة الصامتة", "آخر الحراس", "الصحراء الذهبية", "ظلال الماضي", "العاصفة",
                "البحر الأزرق", "وادي النجوم", "الطريق الطويل", "ليلة القدر", "الفارس الأخير", "جزيرة الأسرار",
                "خلف الجدار", "سباق الزمن", "القلعة", "النجم الساطع"]
series_titles = ["بيت العائلة", "أيام الدراسة", "المحقق", "رحلة الصيف", "الحي القديم", "أسرار المدينة", "الطاهي", "الملعب"]
palettes = [((255, 140, 56), (40, 10, 4)), ((90, 120, 255), (8, 10, 40)), ((40, 200, 170), (4, 30, 30)), ((230, 80, 120), (40, 6, 20)),
            ((250, 200, 80), (40, 24, 4)), ((150, 90, 255), (20, 8, 45)), ((80, 190, 255), (4, 20, 40)), ((240, 110, 70), (30, 10, 8))]

channels = []
n = 100
for cid, names in groups.items():
    for name in names:
        n += 1
        channels.append({"num": n, "name": name, "stream_id": n, "category_id": cid, "stream_icon": f"{BASE}/logo/{n}.png", "epg_channel_id": f"c{n}"})


def poster(i, w=400, h=600, glow=True):
    a, b = palettes[i % len(palettes)]
    im = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(im)
    for y in range(h):
        t = y / h
        d.line([(0, y), (w, y)], fill=tuple(int(a[k] * (1 - t) * 0.55 + b[k] * t) for k in range(3)))
    if glow:
        g = Image.new("RGB", (w, h))
        gd = ImageDraw.Draw(g)
        r = int(w * 0.55)
        cx, cy = int(w * (0.3 + 0.4 * ((i * 37) % 10) / 10)), int(h * 0.38)
        gd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=a)
        im = Image.blend(im, g.filter(ImageFilter.GaussianBlur(w * 0.18)), 0.45)
    return im


def logo(n):
    i = n % len(palettes)
    a, _ = palettes[i]
    im = Image.new("RGBA", (240, 140), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([20, 20, 220, 120], radius=26, fill=a + (255,))
    d.rounded_rectangle([60, 48, 180, 92], radius=12, fill=(255, 255, 255, 230))
    return im


def png(im):
    b = BytesIO()
    im.save(b, "PNG")
    return b.getvalue()


def b64(s):
    return base64.b64encode(s.encode()).decode()


def short_epg(sid):
    i = sid - 101
    start = NOW - (600 + i * 337 % 2400)
    out = []
    for k in range(3):
        st = start + k * 3600
        out.append({"title": b64(shows[(i + 3 * k) % len(shows)]), "description": b64(""), "start_timestamp": st, "stop_timestamp": st + 3600})
    return {"epg_listings": out}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, body, ctype="application/json"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if u.path.startswith("/logo/"):
            return self.send(png(logo(int(u.path.split("/")[-1].split(".")[0]))), "image/png")
        if u.path.startswith("/poster/"):
            return self.send(png(poster(int(u.path.split("/")[-1].split(".")[0]))), "image/png")
        if u.path.startswith("/backdrop/"):
            return self.send(png(poster(int(u.path.split("/")[-1].split(".")[0]), 1280, 720)), "image/png")
        if u.path == "/player_api.php":
            a = q.get("action")
            if a is None:
                return self.send({"user_info": {"auth": 1, "status": "Active", "exp_date": str(NOW + 23 * 86400 + 3600), "max_connections": "2", "active_cons": "1"}})
            if a == "get_short_epg":
                return self.send(short_epg(int(q.get("stream_id", "101"))))
            if a == "get_vod_info":
                i = int(q.get("vod_id", "0"))
                return self.send({"info": {"plot": f"قصة مشوّقة عن {movie_titles[i % len(movie_titles)]}، رحلة مليانة مفاجآت ومشاهد ما تنسى.",
                                           "genre": "دراما، مغامرة", "duration": "01:52:00", "releasedate": "2025",
                                           "cast": "ممثل أول، ممثلة ثانية، ممثل ثالث", "backdrop_path": [f"{BASE}/backdrop/{i}.png"]}})
            if a == "get_series_info":
                i = int(q.get("series_id", "0"))
                eps = {}
                for e in range(1, 9):
                    s = 1 if e <= 5 else 2
                    eps.setdefault(str(s), []).append({"id": f"{i}{e:02d}", "title": f"الحلقة {e if s == 1 else e - 5}", "season": s,
                                                      "episode_num": e if s == 1 else e - 5, "container_extension": "m3u8",
                                                      "info": {"plot": f"وصف قصير للحلقة من {series_titles[i % len(series_titles)]}.", "movie_image": f"{BASE}/backdrop/{i + e}.png"}})
                return self.send({"episodes": eps})
            return self.send([])
        # every stream plays Apple's public test video
        if u.path.startswith(("/live/", "/movie/", "/series/")):
            self.send_response(302)
            self.send_header("Location", SAMPLE)
            self.end_headers()
            return
        self.send_response(404)
        self.end_headers()


def write_data(folder):
    os.makedirs(os.path.join(folder, "catalogs"), exist_ok=True)
    acc = {"id": "demo", "name": "اشتراك تجريبي", "kind": "xtream", "server": BASE, "username": "demo", "password": "demo", "epgURL": ""}
    favs = [f"demo|live|{c['stream_id']}" for c in channels[2:6]]
    state = {"accounts": [acc], "activeId": "demo", "favorites": favs, "resume": {"demo|movie-0": 2900, "demo|movie-3": 1200},
             "recents": [str(c["stream_id"]) for c in channels[:6]], "settings": {"userName": "", "askedName": True}}
    json.dump(state, open(os.path.join(folder, "state.json"), "w", encoding="utf-8"), ensure_ascii=False)
    url = lambda kind, i, ext: SAMPLE
    cat = {
        "liveCats": [{"id": a, "name": b} for a, b in live_cats],
        "live": [{"id": str(c["stream_id"]), "name": c["name"], "logo": c["stream_icon"], "c": c["category_id"], "url": url("live", c["stream_id"], "m3u8"),
                  "epg": c["epg_channel_id"], "n": c["num"], "sid": c["stream_id"]} for c in channels],
        "movieCats": [{"id": f"m{k}", "name": nm} for k, nm in enumerate(["أكشن", "دراما", "كوميديا", "خيال علمي"], 1)],
        "movies": [{"id": str(i), "name": t, "p": f"{BASE}/poster/{i}.png", "c": f"m{i % 4 + 1}", "url": url("movie", i, "m3u8"),
                    "r": f"{6.5 + (i % 7) * 0.4:.1f}", "sid": i} for i, t in enumerate(movie_titles)],
        "seriesCats": [{"id": "s1", "name": "دراما"}, {"id": "s2", "name": "كوميديا"}],
        "series": [{"id": str(i), "name": t, "p": f"{BASE}/poster/{i + 5}.png", "c": f"s{i % 2 + 1}", "plot": f"مسلسل عربي من 8 حلقات.",
                    "r": f"7.{i}", "sid": i} for i, t in enumerate(series_titles)],
        "epg": "", "updated": NOW * 1000, "expiry": (NOW + 23 * 86400 + 3600) * 1000, "maxCon": 2,
    }
    json.dump(cat, open(os.path.join(folder, "catalogs", "demo.json"), "w", encoding="utf-8"), ensure_ascii=False)


if __name__ == "__main__":
    write_data(sys.argv[1] if len(sys.argv) > 1 else "demodata")
    print(f"demo panel on {BASE}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
