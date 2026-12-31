"""Annotated debug video: skeleton, joint angle and rep counter drawn on sampled frames."""

from pathlib import Path

import cv2
from mediapipe.tasks.python.vision import PoseLandmarksConnections

from analysis.pose import TARGET_FPS, Keypoints, Landmark, read_frames
from analysis.reps import Rep
from analysis.series import ARM, LEG, joint_series

# Design-system overlay colours (video is debug tooling, still on-system palette).
_BONE_BGR = (234, 237, 237)  # #ededea
_SCRIM_BGR = (13, 13, 13)
_SCRIM_ALPHA = 0.62

_FONT = cv2.FONT_HERSHEY_SIMPLEX
_FONT_SCALE = 0.7
_FONT_THICKNESS = 2
_TEXT_ORIGIN = (12, 32)

_CONNECTIONS = [(c.start, c.end) for c in PoseLandmarksConnections.POSE_LANDMARKS]


def _current_rep_number(t_ms: int, reps: list[Rep]) -> int:
    for r in reps:
        if r.start_ms <= t_ms <= r.end_ms:
            return r.n
    return sum(1 for r in reps if r.end_ms < t_ms)


def _label(t_ms: int, angle: float | None, reps: list[Rep]) -> str:
    rep_text = f"{_current_rep_number(t_ms, reps):02d}"
    angle_text = "—" if angle is None else f"{round(angle)}°"
    return f"Rep {rep_text} · {angle_text}"


def _point(lm: Landmark, width: int, height: int) -> tuple[int, int]:
    return round(lm.x * width), round(lm.y * height)


def _draw_skeleton(bgr, landmarks: list[Landmark], side: str, joints=ARM) -> None:
    h, w = bgr.shape[:2]
    for a, b in _CONNECTIONS:
        cv2.line(
            bgr,
            _point(landmarks[a], w, h),
            _point(landmarks[b], w, h),
            _BONE_BGR,
            2,
            cv2.LINE_AA,
        )

    sides = ["left", "right"] if side == "both" else [side]
    for s in sides:
        indices = joints[s]
        pts = [_point(landmarks[i], w, h) for i in indices]
        cv2.line(bgr, pts[0], pts[1], _BONE_BGR, 4, cv2.LINE_AA)
        cv2.line(bgr, pts[1], pts[2], _BONE_BGR, 4, cv2.LINE_AA)
        for x, y in pts:
            cv2.rectangle(bgr, (x - 4, y - 4), (x + 4, y + 4), _BONE_BGR, -1)


def _draw_label(bgr, text: str) -> None:
    (tw, th), baseline = cv2.getTextSize(text, _FONT, _FONT_SCALE, _FONT_THICKNESS)
    x, y = _TEXT_ORIGIN
    h, w = bgr.shape[:2]
    x1, y1 = 4, 4
    x2, y2 = min(w, x + tw + 10), min(h, y + th + baseline + 8)
    roi = bgr[y1:y2, x1:x2]
    scrim = roi.copy()
    scrim[:] = _SCRIM_BGR
    bgr[y1:y2, x1:x2] = cv2.addWeighted(scrim, _SCRIM_ALPHA, roi, 1 - _SCRIM_ALPHA, 0)
    cv2.putText(
        bgr,
        text,
        (x, y),
        _FONT,
        _FONT_SCALE,
        _BONE_BGR,
        _FONT_THICKNESS,
        cv2.LINE_AA,
    )


def render(
    video: Path,
    kp: Keypoints,
    side: str,
    reps: list[Rep],
    out: Path,
    *,
    min_visibility: float,
    angle: str = "elbow",
) -> int:
    """Write the sampled frames with skeleton and label to `out`; return frames written.

    The drawn angle is the raw per-frame `joint_series` angle, not the smoothed and
    gap-filled signal used to count reps. Raises ValueError if the decoded video
    size differs from the keypoints size.
    """
    kp_by_t = {f.t_ms: f for f in kp.frames}
    joints = LEG if angle == "knee" else ARM
    angles = dict(joint_series(kp, side, min_visibility, joints))
    writer: cv2.VideoWriter | None = None
    written = 0
    try:
        for t_ms, bgr in read_frames(video):
            if writer is None:
                h, w = bgr.shape[:2]
                if kp.width and kp.height and (w, h) != (kp.width, kp.height):
                    raise ValueError(
                        f"los keypoints son {kp.width}x{kp.height} pero el video es {w}x{h}"
                    )
                writer = cv2.VideoWriter(
                    str(out),
                    cv2.VideoWriter_fourcc(*"mp4v"),
                    TARGET_FPS,
                    (w, h),
                )
                if not writer.isOpened():
                    raise OSError(f"no se pudo escribir el video: {out}")
            kf = kp_by_t.get(t_ms)
            if kf is not None and kf.landmarks is not None:
                _draw_skeleton(bgr, kf.landmarks, side, joints)
            _draw_label(bgr, _label(t_ms, angles.get(t_ms), reps))
            writer.write(bgr)
            written += 1
    finally:
        if writer is not None:
            writer.release()
    return written
