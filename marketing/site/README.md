# Akita SpaceMouse download site

The site in `dist/` is ready to serve as static files. Preview it from the repository root with `python3 -m http.server 8000 --directory marketing/site/dist` and open <http://localhost:8000/>.

## Publish on GitHub Pages

In the repository’s **Settings → Pages**, choose **GitHub Actions** as the source. The **SpaceMouse website** workflow publishes `dist/` when site files change on `main` and can also be run manually from the Actions tab.

The canonical URL is <https://akitaengineering.github.io/Akita-SpaceMouse-Linux/>. After publishing, link to the site from the GitHub repository and submit its [sitemap](https://akitaengineering.github.io/Akita-SpaceMouse-Linux/sitemap.xml) to search engines. If the production hostname or base path changes, update the absolute URLs in `index.html`, `sitemap.xml`, `robots.txt` and `llms.txt`. Crawlers read `robots.txt` at the hostname root. A GitHub Pages project subpath uses the hostname’s root crawler rules.

## Update the downloads

When publishing a new stable release, update the version, date, feature descriptions, archive URL, release notes and checksum URL in `dist/index.html`. Keep the software structured data and `dist/llms.txt` in sync. The development screenshots come from `docs/images/`.
