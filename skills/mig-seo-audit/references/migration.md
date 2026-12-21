# Replacing an existing site

For a launch that takes over from an older site, on the same domain or a new one, when any URL changes. A URL missing from the map becomes a 404 and loses the ranking it had.

## Build the map before the old site goes away

1. Collect every old URL into one list, from all the sources available:
   - the old `sitemap.xml`, and a crawl of the old site's links;
   - Search Console > Performance > Pages, with the longest date range offered. The user exports it;
   - the pages report in Analytics for the last 12 months, and the server's access logs;
   - the Wayback Machine, when the old site is already gone.
2. Write one line per old URL in `docs/handoff/<YYYY-MM-DD>-redirects.txt`, old URL then new URL, separated by a space, both absolute:

   ```text
   https://<domain>/servicos.html https://<domain>/pt/servicos/
   https://<domain>/promo-2019 gone
   ```

3. Send each URL to the page that answers the same need. Several old pages may share one new page when it covers them all. Mark a page `gone` when nothing replaces it, so it returns 404 or 410. Google advises against sending many old URLs to an unrelated page such as the home page.
4. Show the user the `gone` lines and every line where the match is a judgement call.

Done when every collected URL has a line, and the user has approved the map.

## Redirect

- Use 301 or 308, straight to the final URL. Point older redirects at the new destination too, so none of them chain.
- Update internal links, canonicals, hreflang and the sitemap to the new URLs.
- Keep the redirects for as long as possible, at least a year. On a domain change, the old domain has to stay registered with working HTTPS for as long as they run.

## Check

```bash
bash <skill-dir>/scripts/check-redirects.sh <map>
```

`<skill-dir>` is this skill's absolute installed path. The script prints a `FAIL` line for each URL that doesn't reach its new page in one permanent redirect. Run it before the merge on a copy of the map with the local URL in place of the domain, and again on production after the deploy, before the user's Search Console steps.

Done when it reports 0 failed on production.

## Search Console

On a change of domain or subdomain, the user submits a Change of Address in the old site's property, at `https://search.google.com/search-console/settings/change-address`, after the redirects are live. It needs owner access to both properties, and a subdomain that moves elsewhere needs its own. Moves from `http` to `https`, from `www` to the bare domain, or between paths on one domain don't use it.
