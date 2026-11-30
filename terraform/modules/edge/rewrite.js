function handler(event) {
  const request = event.request;
  const path = request.uri;
  // shortcut: extensionless browser routes, update the rule if the SPA uses dotted paths.
  if (!/^\/(api|assets|\.well-known)(\/|$)/.test(path) && !path.split('/').pop().includes('.')) {
    request.uri = '/index.html';
  }
  return request;
}
