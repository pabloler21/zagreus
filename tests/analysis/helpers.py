from pathlib import Path

import cv2


def make_video(path: Path, seconds: float, fps: int = 30, size=(320, 180)) -> Path:
    """Write a plain grey test video; size is (width, height)."""
    writer = cv2.VideoWriter(str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps, size)
    frame = cv2.UMat(size[1], size[0], cv2.CV_8UC3, (90, 90, 90)).get()
    for _ in range(round(seconds * fps)):
        writer.write(frame)
    writer.release()
    return path
