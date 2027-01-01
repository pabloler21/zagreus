// MediaPipe's package logs usage metrics to Google. Zagreus tells people that nothing
// but the body points leaves the computer, so its worker can only reach our own site.
// Import this before the package.
const realFetch = self.fetch.bind(self);

self.fetch = (input, init) => {
  const url = new URL(
    input instanceof Request ? input.url : input,
    self.location.href,
  );
  return url.origin === self.location.origin
    ? realFetch(input, init)
    : Promise.reject(
        new TypeError("cross-origin requests are blocked in this worker"),
      );
};
