/** Fraction done and seconds left at the speed measured so far. */
export function progress(done: number, total: number, elapsed_ms: number) {
  return {
    fraction: total ? done / total : 0,
    secondsLeft: done
      ? Math.ceil(((elapsed_ms / done) * (total - done)) / 1000)
      : null,
  };
}

export type Progress = ReturnType<typeof progress>;
