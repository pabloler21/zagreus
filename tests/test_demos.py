from analysis.pose import Frame, Landmark
from eval.demos import body_box, sources


def body(x1, y1, x2, y2):
    ends = [Landmark(x1, y1, 0.0, 1.0), Landmark(x2, y2, 0.0, 1.0)]
    return [Frame(0, [ends[i % 2] for i in range(33)])]


def test_box_keeps_the_body_inside_the_picture():
    # 200 x 500 px of body: 60 px around, widened to 4:5.
    assert body_box(body(0.4, 0.2, 0.6, 0.7), 1000, 1000) == (252, 140, 748, 760)
    # At the edge it slides inwards instead of leaving the picture.
    x1, y1, x2, y2 = body_box(body(0.0, 0.0, 0.1, 1.0), 1000, 500)
    assert (x1, y1, x2, y2) == (0, 0, 400, 500)


def test_only_public_domain_clips():
    assert "squat_side" in sources()
    # A licence with attribution, and a clip made with AI.
    assert not {"row", "curl_side"} & set(sources())
