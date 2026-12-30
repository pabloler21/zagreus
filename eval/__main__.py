"""uv run python -m eval labels.csv out/reports"""

import argparse
from pathlib import Path

from analysis.config import load_exercise
from eval.metrics import evaluate, read_labels, summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("labels", type=Path)
    parser.add_argument("reports", type=Path)
    args = parser.parse_args()
    rules = {
        name: load_exercise(name).experiment.id
        for name in ("curl_side", "shoulder_press_front")
    }
    try:
        batch = read_labels(args.labels, rules)
        print(summary(*evaluate(batch, args.reports, rules)))
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
