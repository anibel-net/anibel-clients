#!/usr/bin/env python3
"""Local, anonymous fixtures for Apple UI and native playback checks."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import mimetypes
import re
import threading
import time
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent.parent
HOST = "http://127.0.0.1:8774"
VIDEO_ID = "8c52d132-955a-445c-8fa7-2f5739e141d8"
EPISODE = {"id":"episode-1","episode":1,"title":"Пачатак","url":f"https://video.anibel.net/{VIDEO_ID}","type":"sub","resource":2,"released":0,"watched":False}
TITLES = ["Горад пасля дажджу","Далёкі бераг","Летнія дні","На краі лесу"]
CHAPTERS = [{"id": f"chapter-{i}", "chapter": i, "title": f"Раздзел {i}"} for i in (1, 2)]
IMAGE_REQUESTS = {}
IMAGE_LOCK = threading.Lock()


def comment(index, content, replies=()):
    return {"id": str(index), "content": content,
            "user": {"username": "reader", "displayName": "Чытач", "avatar": None},
            "date": {"created": 1797700000000, "updated": 1797700000000},
            "related": {"mediaType": "anime", "mediaId": "media-0"}, "replies": replies}


def cards(kind="anime"):
    return [{"mediaId":f"media-{i}","mediaType":kind,"slug":f"fixture-{i}","title":{"be":title,"ru":title,"en":title,"alt":[]},"poster":f"{HOST}/" + ("poster.png" if i % 2 == 0 else "episode-preview.png"),"year":2026,"status":"finished","rating":8.5,"genres":["drama"],"language":["sub","dub"] if i == 1 else ["sub"],"studio":"Fixture Studio","country":"china","updateType":"SUB","num":1,"hidden":False} for i,title in enumerate(TITLES)]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_json(self, value, status=200):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 <= length <= 1024 * 1024:
            self.send_error(413)
            return
        body = self.rfile.read(length)
        if self.path == "/video":
            self.send_json({"videoId":VIDEO_ID,"title":"Fixture","hls":"/stream.m3u8","host":HOST,"screenshots":["/episode-preview.png"],"subtitles":[{"path":f"{HOST}/subtitle.ass","fonts":[]}],"meta":{"width":640,"height":360,"duraction":10}})
            return
        if self.path == "/fonts-by-names":
            self.send_json([])
            return
        request = json.loads(body)
        operation = request.get("operationName")
        variables = request.get("variables", {})
        values = cards(variables.get("mediaType") or "anime")
        if operation == "LoginMutation":
            data = {"login": {"id": "viewer", "username": "viewer", "role": "user",
                              "email": "viewer@example.invalid", "token": "local-fixture", "avatar": None}}
        elif operation == "CommentsQuery":
            offset, limit = variables["offset"], variables["limit"]
            rows = [comment(1, "Дзякуй за пераклад!", [comment(2, "Рады, што спадабалася!", [comment(3, "Чакаем працяг.")])])]
            rows.extend(comment(i, f"Каментар {i}") for i in range(4, 26))
            data = {"comments": {"docs": rows[offset:offset+limit], "totalDocs": len(rows), "offset": offset, "limit": limit}}
        elif operation == "AddRatingMutation":
            data = {"addRating": "OK" if variables["rating"] == 9 else "ERROR"}
        elif operation == "AddCommentMutation":
            entry = variables["input"]
            if entry.get("replyTo", "root") not in ("root", "1", "2") or entry["content"] == "reject":
                self.send_json({"errors": [{"message": "Invalid fixture comment"}]})
                return
            data = {"addComment": comment(26, entry["content"])}
        elif operation == "SliderQuery":
            data = {"getSlider":[{"id":f"slide-{i}","title":c["title"],"content":{"be":"Новыя гісторыі па-беларуску"},"img":f"{HOST}/poster.png","link":f"https://anibel.net/anime/{c['slug']}"} for i,c in enumerate(values[:2])]}
        elif operation == "FiltersQuery":
            data = {"getFilters":{"years":[2025,2026],"types":["tv","movie"],"studies":["Fixture Studio"],"genres":["action","adventure","drama","comedy","fantasy","romance","thriller","horror","martial-arts","school","music","sports","magic","psychological"],"translators":["Перакладчык"],"editors":["Рэдактар"],"dubbers":["Актор"]}}
        elif operation == "TrendsQuery":
            data = {"getTrends":values}
        elif operation == "UpdatesQuery":
            kind = variables.get("type", "ALL")
            offset, limit = variables["offset"], variables["limit"]
            updates = []
            now = time.time_ns() // 1_000_000
            for i in range(16):
                version = ["SUB", "DUB", "MANGA", "CINEMA", "GAMES"][i % 5] if kind == "ALL" else kind
                category = "anime" if version in ("SUB", "DUB") else version.lower()
                update = dict(values[i % len(values)], mediaType=category, updateType=version)
                timestamp = now - (5 * 60_000 if i == 0 else i * 86_400_000)
                if version in ("GAMES", "CINEMA"):
                    update.update(date={"created": timestamp}, num=None)
                else:
                    update.update(released=str(timestamp), num=i + 1)
                updates.append(update)
            data = {"getUpdatesList": {"docs": updates[offset:offset+limit], "totalDocs": len(updates)}}
        elif operation in ("MediaListQuery", "MediaListSafeQuery"):
            filters = variables.get("filters") or {}
            offset, limit = variables["offset"], variables["limit"]
            if not any(filters.values()) and variables.get("mediaType") == "anime":
                values.extend(dict(values[i % 4], mediaId=f"media-{i}", slug=f"fixture-{i}",
                                   title={"be": f"Тайтл {i}", "ru": f"Тайтл {i}"}, genres=[]) for i in range(4, 33))
            selected = [c for c in values if
                        (not filters.get("translators") or c["mediaId"] == "media-0") and
                        (not filters.get("dubbers") or c["mediaId"] == "media-1") and
                        (not filters.get("genres") or any(g in c["genres"] for g in filters["genres"])) and
                        (not filters.get("year") or c["year"] in filters["year"]) and
                        (not filters.get("studies") or c["studio"] in filters["studies"]) and
                        (not filters.get("status") or c["status"] == filters["status"]) and
                        (not filters.get("country") or c["country"] == filters["country"]) and
                        (not filters.get("language") or any(g in c["language"] for g in filters["language"]))]
            data = {"getMediaList":{"docs":selected[offset:offset+limit],"totalDocs":len(selected),"limit":limit,"offset":offset}}
        elif operation == "SearchQuery":
            data = {"search":[c for c in values if variables.get("query","").lower() in c["title"]["be"].lower()]}
        elif operation in ("MediaQuery", "MediaSafeQuery"):
            detail = next((c.copy() for c in values if c["slug"]==variables.get("slug")), values[0].copy())
            detail.update({"description":{"be":"Лакальны прыклад для праверкі інтэрфейсу і відэа. Гісторыя горада, які змяняецца пасля дажджу. Героі шукаюць свой шлях, знаходзяць сяброў і вучацца давяраць адно аднаму."},"wallpaper":f"{HOST}/poster.png","favorite":False,"studio":"Fixture Studio","country":"JP","translators":["Перакладчык"],"editors":["Рэдактар"],"dubbers":["Актор"],"episodes":[EPISODE],"chapters":CHAPTERS if detail["mediaType"] == "manga" else [],"recommendations":values[2:],"relations":values[1:2]})
            detail.update(disableComments=detail["mediaId"] == "media-2", iRated=6 if self.headers.get("Authorization") else None)
            if detail["mediaId"] == "media-1":
                detail["description"]["be"] *= 12
            if detail["mediaId"] == "media-3":
                detail["wallpaper"] = f"{HOST}/missing.png"
            data = {"media":detail}
        elif operation == "ChaptersQuery":
            data = {"chapters":{"docs":CHAPTERS,"totalDocs":len(CHAPTERS),"offset":0,"limit":1000}}
        elif operation == "ChapterQuery":
            chapter = next(c.copy() for c in CHAPTERS if c["chapter"] == variables["chapter"])
            chapter["images"] = [{"large":f"{HOST}/poster.png"}, {"large":f"{HOST}/episode-preview.png"}]
            data = {"chapter":chapter}
        elif operation in ("MarkAsMutation", "RemoveMarkMutation"):
            data = {"markAs" if operation == "MarkAsMutation" else "removeMark":"SUCCESS"}
        elif operation == "EpisodesQuery":
            if variables.get("mediaId") not in [c["mediaId"] for c in values]:
                self.send_json({"errors":[{"message":"Fixture media ID is invalid"}]},400)
                return
            episodes = [dict(EPISODE, id=f"episode-{i}", episode=i, title=["Пачатак","Новая сустрэча","Далёкі шлях"][i-1]) for i in range(1,4)]
            if variables["mediaId"] == "media-1":
                episodes.append(dict(EPISODE, id="dub-1", type="dub", title="Агучаная версія"))
            if variables["mediaId"] == "media-3":
                episodes = [dict(EPISODE, id="drive", resource=1, url="https://drive.google.com/file/d/fixture-id/preview")]
            docs = [e for e in episodes if e["type"] == variables["type"] and e["resource"] == variables["resource"]]
            data = {"episodes": {"docs": docs, "totalDocs": len(docs), "limit": 100, "offset": 0}}
        else:
            self.send_json({"errors":[{"message":"Fixture operation is not supported"}]},400)
            return
        self.send_json({"data":data})

    def do_GET(self):
        path = urlsplit(self.path).path
        image_request = None
        if path == "/subtitle.ass":
            body = b"[Script Info]\nScriptType: v4.00+\nPlayResX: 640\nPlayResY: 360\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,38,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,20,1\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.00,0:00:09.00,Default,,0,0,0,,Anibel.Net subtitle fixture\n"
            content_type = "text/plain"
        elif path == "/stream.m3u8":
            body = b"""#EXTM3U
#EXT-X-VERSION:7
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="sub",NAME="English",LANGUAGE="en",DEFAULT=NO,AUTOSELECT=YES,URI="en.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=950000,RESOLUTION=640x360,SUBTITLES="sub"
360.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=280000,RESOLUTION=320x180,SUBTITLES="sub"
180.m3u8
"""
            content_type = "application/vnd.apple.mpegurl"
        elif path in ("/360.m3u8", "/180.m3u8", "/en.m3u8"):
            playlist = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:10\n"
            if path == "/en.m3u8":
                playlist += "#EXTINF:10.0,\nen.vtt\n"
            else:
                height = path[1:4]
                playlist += f'#EXT-X-MAP:URI="{height}-init.mp4"\n'
                playlist += "".join(f"#EXTINF:2.0,\n{height}-{i}.m4s\n" for i in range(5))
            body = (playlist + "#EXT-X-ENDLIST\n").encode()
            content_type = "application/vnd.apple.mpegurl"
        elif path == "/en.vtt":
            body = b"WEBVTT\n\n00:00:00.000 --> 00:00:09.000\nEnglish fixture\n"
            content_type = "text/vtt"
        elif path in ("/poster.png", "/episode-preview.png") or re.fullmatch(r"/(180|360)-(init\.mp4|[0-4]\.m4s)", path):
            file = ROOT / ("apps/android/app/src/main/res/drawable-nodpi/anibel_logo.png" if path=="/poster.png" else "artifacts/apple/fixtures/" + path[1:])
            if not file.is_file():
                self.send_error(404)
                return
            body = file.read_bytes()
            content_type = "video/mp4" if path.endswith(".m4s") else mimetypes.guess_type(file.name)[0]
            if path.endswith(".png"):
                with IMAGE_LOCK:
                    image_request = IMAGE_REQUESTS[self.path] = IMAGE_REQUESTS.get(self.path, 0) + 1
        else:
            self.send_error(404)
            return
        total = len(body)
        requested = self.headers.get("Range", "")
        partial = requested.startswith("bytes=")
        start, end = 0, total - 1
        if partial:
            try:
                first, last = requested[6:].split("-",1)
                start = int(first) if first else max(0,total-int(last))
                end = min(total-1,int(last)) if last and first else total-1
                if not 0 <= start <= end < total: raise ValueError()
            except ValueError:
                self.send_error(416)
                return
            body = body[start:end+1]
        self.send_response(206 if partial else 200)
        self.send_header("Content-Type",content_type)
        self.send_header("Content-Length",str(len(body)))
        self.send_header("Accept-Ranges","bytes")
        if image_request is not None:
            self.send_header("Cache-Control", "public, max-age=0")
            self.send_header("X-Fixture-Image-Request", str(image_request))
        if partial: self.send_header("Content-Range",f"bytes {start}-{end}/{total}")
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    print(HOST,flush=True)
    ThreadingHTTPServer(("127.0.0.1",8774),Handler).serve_forever()
