"""Guard tests: proxy/HTTPS split, Pi-hole v6 env, DNS override, entry point.

These encode invariants learned from real breakage:
- nginx treats a port with ANY ssl listen as an SSL socket, so plain HTTP
  on a shared service port returns 400. HTTPS lives on 443 only.
- Pi-hole v6 ignores WEBPASSWORD; FTLCONF_webserver_api_password is authoritative.
- DNS :53 is published only via docker-compose.pihole-dns.yml.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def listen_directives(text):
    out = []
    for line in text.splitlines():
        parts = line.strip().rstrip(';').split()
        if len(parts) >= 2 and parts[0] == 'listen':
            out.append((parts[1], 'ssl' in parts[2:]))
    return out


def test_https_template_only_listens_on_443():
    text = (ROOT / 'configs/nginx/proxy/https.conf.template').read_text()
    listens = listen_directives(text)
    assert listens, 'https template has no listeners'
    assert all(port == '443' for port, _ in listens), listens
    assert all(ssl for _, ssl in listens), '443 must be ssl'


def test_default_conf_is_plain_http_and_disjoint_from_https():
    default_ports = {p for p, ssl in listen_directives((ROOT / 'configs/nginx/proxy/default.conf').read_text()) if not ssl}
    https_ports = {p for p, _ in listen_directives((ROOT / 'configs/nginx/proxy/https.conf.template').read_text())}
    assert not (default_ports & https_ports), (default_ports & https_ports)


def test_pihole_proxy_redirects_root_to_admin():
    text = (ROOT / 'configs/nginx/proxy/default.conf').read_text()
    assert 'location = / { return 301 /admin$args; }' in text


def test_dashboard_pihole_card_links_to_admin():
    text = (ROOT / 'configs/web/index.html').read_text()
    assert "port: 8053, path: '/admin'" in text
    assert "(s.path || '/')" in text


def test_pihole_v6_password_env():
    text = (ROOT / 'docker-compose.yml').read_text()
    assert 'FTLCONF_webserver_api_password=${PIHOLE_PASSWORD' in text
    assert 'WEBPASSWORD=' not in text
    assert 'FTLCONF_LOCAL_IPV4' not in text


def test_dns_override_publishes_53_and_script_whitelists_stubs():
    override = (ROOT / 'docker-compose.pihole-dns.yml').read_text()
    assert '"53:53/tcp"' in override and '"53:53/udp"' in override
    script = (ROOT / 'scripts/enable-pihole-dns.sh').read_text()
    bs = chr(92)
    pattern = '127' + bs + '.0' + bs + '.0' + bs + '.(53|54)'
    assert pattern in script, 'must whitelist both systemd-resolved loopback stubs'


def test_single_entry_point_and_shim():
    entry = (ROOT / 'scripts/servicepi.sh').read_text()
    for cmd in ('install)', 'update)', 'uninstall)', 'enable-dns)', 'status)'):
        assert cmd in entry, cmd
    shim = (ROOT / 'scripts/agent-install.sh').read_text()
    assert 'exec' in shim and 'install.sh' in shim
    install = (ROOT / 'scripts/install.sh').read_text()
    assert 'compose_files()' in install and '--yes' in install
