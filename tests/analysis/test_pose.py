from analysis.pose import sample_indices


def test_sample_30fps_keeps_every_other_frame():
    ts = [i * 1000 / 30 for i in range(30)]
    assert sample_indices(ts, 15) == list(range(0, 30, 2))


def test_sample_60fps_keeps_every_fourth_frame():
    ts = [i * 1000 / 60 for i in range(60)]
    assert sample_indices(ts, 15) == list(range(0, 60, 4))


def test_sample_drops_repeated_and_backwards_timestamps():
    ts = [0, 0, 70, 66, 140, 140, 210]
    assert sample_indices(ts, 15) == [0, 2, 4, 6]


def test_sample_keeps_rounded_timestamps_strictly_increasing():
    ts = [0.0, 66.4, 66.6, 133.2]
    kept = sample_indices(ts, 15)
    rounded = [round(ts[i]) for i in kept]
    assert rounded == sorted(set(rounded))
