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


def keypoints_with(
    width=200,
    height=100,
    left=((0, 0), (0.5, 0.5), (1, 0)),
    right=((0, 0), (0.5, 0.5), (1, 0)),
    left_vis=1.0,
    right_vis=1.0,
    frames=1,
):
    """Keypoints with `frames` identical frames; left/right are (shoulder, elbow, wrist)."""
    from analysis.pose import Frame, Keypoints, Landmark

    lms = [Landmark(0.5, 0.5, 0.0, 0.0)] * 33
    for idx, pts, vis in (
        ((11, 13, 15), left, left_vis),
        ((12, 14, 16), right, right_vis),
    ):
        for i, (x, y) in zip(idx, pts, strict=True):
            lms[i] = Landmark(x, y, 0.0, vis)
    return Keypoints(
        "v.mp4", width, height, 1000, [Frame(t * 67, lms) for t in range(frames)]
    )
