"""Prepare a local RGBA test stream from an animated press."""

import argparse
import struct
from pathlib import Path

import cv2

from analysis.pose import read_frames


def prepare(video: Path):
    output = Path("out/sim.rgba")
    output.parent.mkdir(exist_ok=True)
    size = None
    with output.open("wb") as stream:
        for _, frame in read_frames(video):
            h, w = frame.shape[:2]
            scale = min(1, 512 / max(w, h))
            dimensions = (round(w * scale), round(h * scale))
            if size is None:
                size = dimensions
                stream.write(struct.pack("<II", *size))
            if size != dimensions:
                raise ValueError("Frame size changed")
            frame = cv2.resize(frame, size)
            stream.write(cv2.cvtColor(frame, cv2.COLOR_BGR2RGBA).tobytes())
    if size is None:
        raise ValueError("No frames")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    prepare(parser.parse_args().video)
