# ネットワーク図

自宅のネットワークと、そこへ外から届く経路の図です。
設定の詳しい理由は図に書かずに、
図から辿れるように実装のファイルを示します。

## 全体図

### 物理的な繋がり

マシンがどの回線に繋がっているかの図です。
tailnetやCloudflare Tunnelのような論理的な経路は次の図に分けています。

```mermaid
flowchart TB
  subgraph NET["インターネット"]
    direction LR
    %% 宣言の順で並びを決めている理由はMOBILEに書いている。
    %% 描かれる順はCloudflare、Tailscale、MuseのVM。
    ts@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/tailscale.svg", label: "Tailscaleの<br/>調整サーバとDERP", pos: "b", h: 32, constraint: "on" }
    muse@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/server.svg", label: "MuseのVM", pos: "b", h: 32, constraint: "on" }
    cf@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/cloudflare.svg", label: "Cloudflare", pos: "b", h: 32, constraint: "on" }
  end

  subgraph MOBILE["持ち歩く端末"]
    direction LR
    %% 横に並べたサブグラフでは、最後に宣言したノードが先頭に描かれる。
    %% 見えないリンクで順を決めると横並びの指定が効かなくなるので、
    %% 宣言の順で並びを決めている。
    %% 描かれる順はcreep、paint、lacquer。
    paint@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/android.svg", label: "paint<br/>スマートフォン", pos: "b", h: 32, constraint: "on" }
    lacquer@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/android.svg", label: "lacquer<br/>タブレット", pos: "b", h: 32, constraint: "on" }
    creep@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "creep<br/>ラップトップ", pos: "b", h: 40, constraint: "on" }
  end

  subgraph HOME["自宅"]
    router@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/router.svg", label: "Aterm WX11000T12<br/>ルータ、Wi-Fiのアクセスポイント", pos: "b", h: 40, constraint: "on" }
    subgraph LAN["自宅LAN<br/>IPv4は192.168.10.0/24、IPv6はグローバルアドレス"]
      direction LR
      subgraph SEM["seminar<br/>常時稼働のサーバ"]
        seminar@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "seminar<br/>NixOS", pos: "b", h: 40, constraint: "on" }
        subgraph SEMCT["NixOS Container"]
          ynspise@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "ynspise<br/>NixOS", pos: "b", h: 40, constraint: "on" }
        end
        seminar -- "コンテナとして動かす" --> SEMCT
      end
      subgraph DESK["デスクトップPC<br/>SSDごとに別のOSを起動"]
        direction LR
        %% 宣言の順で並びを決めている理由はMOBILEに書いている。
        %% 描かれる順はbullet、pristine、SSD0086。
        pristine@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/windows.svg", label: "pristine<br/>Windows Game<br/>SN850X", pos: "b", h: 40, constraint: "on" }
        ssd@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/windows.svg", label: "SSD0086<br/>Windows Work、WSL2<br/>SN850", pos: "b", h: 40, constraint: "on" }
        bullet@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "bullet<br/>NixOS<br/>SN8100", pos: "b", h: 40, constraint: "on" }
      end
    end
  end

  NET -- "自宅の回線事業者" ---- router
  router -- "有線" --- SEM & DESK
  NET -- "携帯回線<br/>外出先のWi-Fi" --- MOBILE
  MOBILE -. "在宅時はWi-Fi" .- router
```

デスクトップPCのOSは同じPCの別のSSDから起動するので、
同時には動きません。
SSD0086はWindowsの上のWSL2でNixOSを動かしています。
pristineはこのリポジトリでは管理していません。

### 入口と論理的な経路

インターネットや外出先から、
自宅のマシンへ届く経路の図です。

```mermaid
flowchart TB
  user["インターネットの利用者"]
  cf["Cloudflareのエッジ<br/>*.ncaq.net"]
  user --> cf

  subgraph MUSE["Museのランタイム"]
    muse["MuseのVM"]
    museproxy["tailnet用プロキシ"]
  end
  muse -- "HTTP CONNECT" --> museproxy

  subgraph TN["tailnet border-saurolophus.ts.net"]
    subgraph SEM["seminar"]
      cfd["cloudflared"]
      ynspise["ynspise"]
    end
    bullet["bullet"]
    ssd["SSD0086"]
    creep["creep"]
    android["paint、lacquer"]
  end

  cf -- "seminarから外向きに張ったトンネル" --> cfd
  museproxy -- "ssh" --> ynspise
  creep -. "外出時のexit node" .-> SEM
  SEM -- "自宅LANでWake-on-LAN" --> bullet
```

- Cloudflare Tunnelはseminarのcloudflaredが外向きに繋ぐので、
  自宅のルータで待ち受けを開けずにインターネットへ公開できます。
  公開している名前は`nixos/host/seminar/cloudflare-tunnel.nix`にあります
- 全てのNixOSのホストはtailnetに参加しています(`nixos/core/tailscale.nix`)。
  WSL2のSSD0086とコンテナのynspiseも参加しています
- MuseのVMはtailnetに参加しておらず、
  ランタイムのtailnet用プロキシを経由してynspiseへsshで入ります。
  経路は`home/muse/ynspise.nix`と`pkgs/muse-tunnel-connect`にあります
- creepは外出先でseminarをexit nodeにします。
  切り替えは`nixos/laptop/tailscale-exit-node.nix`、
  広告は`nixos/host/seminar/tailscale-exit-node.nix`にあります
- seminarは常時稼働していてtailnetからいつでも入れるので、
  外出先からbulletを使う時はseminarからWake-on-LANで起動します
  (`nixos/host/seminar/wake-on-lan.nix`)
