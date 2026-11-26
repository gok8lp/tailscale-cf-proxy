# tailscale-cf-proxy

**Tailscale'i engelleyen ağlarda (okul, şirket, otel) Tailscale'i Cloudflare Tunnel üzerinden çalıştırma.**

*English summary below.*

Bazı ağlar dışarıya UDP'yi kapatır ve `*.tailscale.com` adreslerine giden TLS bağlantılarını SNI'ye bakarak keser. Böyle bir ağda Tailscale ne koordinasyon sunucusuna ne de DERP relay'lerine ulaşabilir ve tamamen çalışmaz. Cloudflare adresleri ise genelde açıktır.

Bu depo Tailscale'in HTTPS trafiğini, evdeki (ya da herhangi bir) sunucunuza giden bir **Cloudflare Tunnel** içinden geçirir. Ağ yalnızca "Cloudflare'e HTTPS" görür.

```
laptop: tailscaled ──HTTPS_PROXY──► 127.0.0.1:18888 (cloudflared access tcp)
   ──► Cloudflare (tsproxy.ornek.com)
   ──► sunucu: cloudflared ──► tinyproxy 127.0.0.1:18888
   ──► controlplane.tailscale.com, derp*.tailscale.com (yalnız 443/80)
```

- **Kapalı proxy:** tinyproxy yalnız `*.tailscale.com` (ve isteğe bağlı kendi DERP'iniz) adreslerine izin verir. Başka her istek reddedilir.
- **Otomatik:** İstemcideki NetworkManager betiği ağ değiştiğinde Tailscale'e doğrudan ulaşılıp ulaşılamadığını dener. Ulaşılamıyorsa proxy'yi açar, ulaşılıyorsa kapatır. Normal ağlarda hiçbir şey değişmez.
- **İsteğe bağlı kendi DERP'iniz:** Gecikmeyi düşürür (ölçümümüzde 241–428 ms → 133 ms).

## Gereksinimler

- Sunucu: Docker + Compose, Cloudflare'de yönetilen bir alan adı, `cloudflared` ile **yerel yönetilen** bir tünel (`config.yml` içinde `ingress`). Sunucunun kendisi Tailscale'e normal şekilde bağlı olmalı.
- İstemci: Linux + systemd + NetworkManager, `cloudflared`, `tailscale`.

## Kurulum

### 1. Sunucu: proxy

```bash
cp -r server/ts-proxy /opt/stacks/ts-proxy
cd /opt/stacks/ts-proxy
docker compose up -d --build
# Test: tailscale açık (302), diğerleri kapalı (000/403) olmalı
curl -s -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:18888 https://controlplane.tailscale.com/
curl -s -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:18888 https://www.google.com/
```

### 2. Sunucu: tünel rotası

Tünel yapılandırmanıza, en alttaki `http_status:404` satırından **önce** ekleyin (`server/cloudflared-ingress.example.yml`):

```yaml
  - hostname: tsproxy.ornek.com
    service: tcp://127.0.0.1:18888
```

```bash
cloudflared tunnel --config /etc/cloudflared/config.yml ingress validate
cloudflared tunnel route dns <TUNEL-ID> tsproxy.ornek.com
systemctl restart cloudflared
```

### 3. İstemci

```bash
sudo ./client/install.sh tsproxy.ornek.com
```

Betik şunları kurar:
- `ts-cf-proxy.service`: Yerel kapıyı (`127.0.0.1:18888`) açar.
- `/etc/tailscale-proxy.env`: Proxy ayarı.
- `/etc/NetworkManager/dispatcher.d/90-ts-proxy`: Ağa göre proxy'yi açıp kapatır.

Engelli bir ağda kontrol:

```bash
journalctl -t ts-proxy -n 5     # "proxy acildi" görmelisiniz
tailscale status
tailscale ping <sunucu>
```

## İsteğe bağlı: kendi DERP relay'iniz

UDP kapalıyken trafik Tailscale'in en yakın DERP'inden (ör. Frankfurt) geçer, yani paket sunucudan yurtdışına gidip geri döner. Sunucuya kendi DERP'inizi kurarsanız bu yol kısalır.

1. `server/derper/` klasörünü sunucuya kopyalayın. `compose.yaml` içindeki `DERP_HOST`, `DOCKER0_IP` ve sertifika yollarını doldurun (Let's Encrypt wildcard sertifikası işe yarar). Ardından `docker compose up -d --build` çalıştırın.
2. Sunucunun **ve** istemcinin `/etc/hosts` dosyasına `DOCKER0_IP derp.ornek.com` satırını ekleyin. Bağlantı yine proxy'den geçer, bu satır yalnız ismin çözülebilmesi içindir.
3. tinyproxy `filter` dosyasına `^derp\.ornek\.com$` ve `^DOCKER0_IP$` (noktaları `\.` ile), `tinyproxy.conf` dosyasına `ConnectPort 18444` ekleyin.
4. Tailscale yönetim panelinde politika dosyasına `server/derper/policy-derpmap.example.hujson` içeriğini ekleyin.

`STUNPort: -1` sayesinde UDP'si açık cihazlar bu bölgeyi ana relay olarak seçmez. Yalnız engelli ağdaki istemci seçer, diğer cihazlar etkilenmez.

**Not:** `IPv4` alanını boş bırakmayın. Boş kalırsa tailscaled `named node has no v4 address` uyarısı verir ve bölgeyi aday saymaz.

## Neler bilinmeli

- **Hız sınırlı.** Tailscale trafiği TCP → WireGuard → DERP (TCP) → WebSocket → Cloudflare şeklinde iç içe geçer. TCP içinde TCP taşınması ve yüksek gecikme yüzünden ölçümümüzde ham tünel 17 Mbit/s iken Tailscale üzerinden SSH 2–3 Mbit/s kaldı. SSH, paket güncellemesi ve küçük işler için yeterli. Büyük dosyalar için doğrudan Cloudflare üzerinden yayınlanan servisleri kullanın.
- **Proxy'ye parola koymayın.** tailscaled proxy URL'sini (içindeki kullanıcı adı ve parolayla birlikte) loglarına ve Tailscale log sunucusuna yazar. Ek koruma istiyorsanız Cloudflare Access service token kullanın (`cloudflared access tcp --service-token-id ... --service-token-secret ...`). Token yalnız cloudflared'de kalır.
- **Upstream değişimi.** Telefon hotspot'u gibi, ağ adı aynı kalıp çıkış yolu değişen durumlarda NetworkManager olay göndermeyebilir. O zaman betiği elle çalıştırın: `sudo /etc/NetworkManager/dispatcher.d/90-ts-proxy wlan0 up`.
- **Kurallar.** Bu araç yalnız kendi trafiğinizi kendi sunucunuz üzerinden geçirir, ağın hiçbir cihazına dokunmaz. Yine de bulunduğunuz kurumun kullanım kurallarını kontrol etmek sizin sorumluluğunuzdadır.

## Kaldırma

```bash
sudo systemctl disable --now ts-cf-proxy
sudo rm /etc/NetworkManager/dispatcher.d/90-ts-proxy /etc/systemd/system/ts-cf-proxy.service \
        /etc/systemd/system/tailscaled.service.d/cf-proxy.conf /etc/tailscale-proxy.env
sudo systemctl daemon-reload && sudo systemctl restart tailscaled
```

---

## English summary

Run Tailscale on networks that block UDP and reset TLS connections to `*.tailscale.com` by SNI (common on school/campus networks). `tailscaled` is pointed at a local `cloudflared access tcp` endpoint via `HTTPS_PROXY`. Cloudflare Tunnel carries the traffic to a tinyproxy on your own server, which only allows `*.tailscale.com:443/80`. A NetworkManager dispatcher script turns the proxy on only when Tailscale's control plane is unreachable directly. An optional self-hosted DERP (STUN disabled, so only UDP-less clients pick it) cuts latency. Don't put credentials in the proxy URL: tailscaled logs it. Expect a few Mbit/s through Tailscale (TCP-over-TCP); it is fine for SSH and updates.

Lisans: MIT
