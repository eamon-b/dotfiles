# Variety image source: NASA Astronomy Picture of the Day (source type "apodfeed").
#
# Variety's built-in APOD source scrapes apod.nasa.gov/apod/archivepix.html, but
# APOD moved to science.nasa.gov (the old URLs redirect to pages it can't parse),
# so it downloads nothing and Variety falls back to /usr/share/backgrounds.
#
# Each queue fill takes the RSS feed (the last 30 days, each with an <apod:hdurl>)
# plus random days from the archive since 2019. Old apod.nasa.gov/apod/apYYMMDD.html
# URLs still redirect to the day's science.nasa.gov page, whose first link to
# assets.science.nasa.gov/content/dam/.../apod/ is the full-size image.
#
# Pictures that Variety would never show on this screen (smaller than its minimum
# size, or not landscape, both set in variety.conf), and near-square ones (narrower
# than MIN_ASPECT, which zooming to fill a 16:9 screen would crop hard), are skipped
# before download:
# the first 256 KB of the image is enough to read its dimensions. Sizes are cached
# in the download folder (sizes.json), so a changed minimum takes effect without
# probing again.
#
# Installed by install.sh to ~/.config/variety/plugins/; install.sh also enables
# the source in variety.conf.

import datetime
import json
import logging
import os
import random
import re

from PIL import ImageFile

from variety.plugins.downloaders.SimpleDownloader import SimpleDownloader
from variety.Util import Util

logger = logging.getLogger("variety")

FEED_URL = "https://science.nasa.gov/feed/apod-basic/"
SITE_URL = "https://science.nasa.gov/apod/"
DAY_URL = "https://apod.nasa.gov/apod/ap%s.html"  # %s = YYMMDD
ARCHIVE_START = datetime.date(2019, 1, 1)  # earlier pictures are mostly small
RANDOM_DAYS_PER_FILL = 30
PROBE_BYTES = 256 * 1024
MAX_TRIES_PER_DOWNLOAD = 15
MIN_ASPECT = 1.2  # width / height
IMAGE_LINK = re.compile(
    r'href="(https://assets\.science\.nasa\.gov/content/dam/science/cds/apod/[^"]+\.(?:jpe?g|png))"',
    re.IGNORECASE,
)


class NasaAPODFeedDownloader(SimpleDownloader):
    DESCRIPTION = "NASA Astronomy Picture of the Day (RSS feed)"

    def __init__(self):
        super().__init__()
        self._sizes = None

    @classmethod
    def get_info(cls):
        return {
            "name": "NasaAPODFeedDownloader",
            "description": cls.DESCRIPTION,
            "author": "dotfiles",
            "version": "0.2",
        }

    def get_description(self):
        return self.DESCRIPTION

    def get_source_type(self):
        return "apodfeed"

    def get_source_name(self):
        return "NASA APOD"

    def get_folder_name(self):
        return "nasa_apod_feed"

    def get_source_location(self):
        return SITE_URL

    # Queue items are (page_url, image_url); image_url is None for archive days,
    # whose page is only fetched when the item comes up.
    def fill_queue(self):
        logger.info(lambda: "Filling APOD queue from RSS feed and archive")
        feed = []
        try:
            soup = Util.xml_soup(FEED_URL)
            for item in soup.find_all("item"):
                page, hdurl = item.find("link"), item.find("hdurl")
                if page and hdurl:  # video days have no image
                    feed.append((page.get_text(strip=True), hdurl.get_text(strip=True)))
        except Exception:
            logger.exception(lambda: "APOD: could not read the RSS feed")

        span = (datetime.date.today() - ARCHIVE_START).days
        days = {
            ARCHIVE_START + datetime.timedelta(random.randrange(span))
            for _ in range(RANDOM_DAYS_PER_FILL)
        }
        archive = [(DAY_URL % d.strftime("%y%m%d"), None) for d in days]

        # download_one pops from the end: the latest 3 feed days first, then the rest mixed
        rest = feed[3:] + archive
        random.shuffle(rest)
        return rest + feed[:3][::-1]

    def download_queue_item(self, queue_item):
        # Variety asks for one download every few minutes and most days don't fit
        # (too small, portrait, video), so keep going through the queue: probing a
        # day is cheap (one page and 256 KB of image).
        for _ in range(MAX_TRIES_PER_DOWNLOAD):
            path = self._try_item(queue_item)
            if path or not self.queue:
                return path
            queue_item = self.queue.pop()
        return None

    def _try_item(self, queue_item):
        page_url, img_url = queue_item
        if img_url is None:
            try:
                r = Util.request(page_url)
            except Exception:
                logger.info(lambda: "APOD: could not fetch " + page_url, exc_info=True)
                return None
            page_url = r.url  # the science.nasa.gov page it redirected to
            m = IMAGE_LINK.search(r.text)
            if not m:
                logger.info(lambda: "APOD: no image on " + page_url)
                return None
            img_url = m.group(1)

        if not img_url.lower().endswith((".jpg", ".jpeg", ".png")):
            return None
        if self.is_in_banned(page_url) or self.is_in_banned(img_url):
            logger.info(lambda: "APOD: banned, skipping " + page_url)
            return None
        if self.is_in_downloaded(img_url):
            return None

        size = self._image_size(img_url)
        if size and (self.is_size_inadequate(*size) or size[0] < MIN_ASPECT * size[1]):
            logger.info(
                lambda: "APOD: %dx%d is too small or not wide enough, skipping %s" % (*size, img_url)
            )
            return None

        logger.info(lambda: "APOD image: " + img_url)
        return self.save_locally(page_url, img_url)

    def _image_size(self, img_url):
        sizes = self._load_sizes()
        if img_url not in sizes:
            try:
                r = Util.request(
                    img_url, stream=True, headers={"Range": "bytes=0-%d" % (PROBE_BYTES - 1)}
                )
                parser = ImageFile.Parser()
                parser.feed(r.raw.read(PROBE_BYTES))
                r.close()
                if not parser.image:
                    return None
                sizes[img_url] = list(parser.image.size)
                self._save_sizes()
            except Exception:
                logger.info(lambda: "APOD: could not probe size of " + img_url, exc_info=True)
                return None
        return tuple(sizes[img_url])

    def _sizes_file(self):
        return os.path.join(self.target_folder, "sizes.json")

    def _load_sizes(self):
        if self._sizes is None:
            try:
                with open(self._sizes_file(), encoding="utf8") as f:
                    self._sizes = json.load(f)
            except Exception:
                self._sizes = {}
        return self._sizes

    def _save_sizes(self):
        try:
            os.makedirs(self.target_folder, exist_ok=True)
            tmp = self._sizes_file() + ".tmp"
            with open(tmp, "w", encoding="utf8") as f:
                json.dump(self._sizes, f)
            os.replace(tmp, self._sizes_file())
        except Exception:
            logger.info(lambda: "APOD: could not save sizes.json", exc_info=True)
