# ネットワーク図

自宅のネットワークと、そこへ外から届く経路の図です。
設定の詳しい理由は図に書かずに、
図から辿れるように実装のファイルを示します。

線の色は、
その繋がりがどこを通るかを表します。

- 赤: パブリックなインターネット
- 青: tailnet
- 橙: 自宅LAN
- 黒: マシンの中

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
    muse@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/muse.svg", label: "MuseのVM", pos: "b", h: 32, constraint: "on" }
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

  %% 色を付ける線には`@`の前にIDを書いて、下のclassで色を割り当てる。
  %% `&`でまとめるとIDが1本にしか付かないので、色を付ける線は1本ずつ書く。
  NET net_router@-- "自宅の回線事業者" ---- router
  router router_sem@-- "有線" --- SEM
  router router_desk@-- "有線" --- DESK
  NET net_mobile@-- "携帯回線<br/>外出先のWi-Fi" --- MOBILE
  MOBILE mobile_router@-. "在宅時はWi-Fi" .- router

  classDef internet stroke:#e5484d,stroke-width:2px
  classDef lan stroke:#f76b15,stroke-width:2px
  class net_router,net_mobile internet
  class router_sem,router_desk,mobile_router lan

  %% ロゴの画像に白い背景を敷く。
  %% GitHubのダークモードでは図の背景が暗くなり、黒っぽいロゴが見えなくなるため。
  %% 画像のノードを足したらここにも足す。
  classDef logo fill:#ffffff,stroke:#cccccc
  class ts,muse,cf,paint,lacquer,creep,router,seminar,ynspise,pristine,ssd,bullet logo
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

  subgraph NET["インターネット"]
    direction LR
    musevm@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/muse.svg", label: "MuseのVM", pos: "b", h: 32, constraint: "on" }
    ts@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/tailscale.svg", label: "Tailscaleの<br/>調整サーバとDERP", pos: "b", h: 32, constraint: "on" }
    cf@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/cloudflare.svg", label: "Cloudflareのエッジ<br/>*.ncaq.net", pos: "b", h: 32, constraint: "on" }
  end

  subgraph TN["tailnet border-saurolophus.ts.net<br/>IPv4は100.64.0.0/10、IPv6はfd7a:115c:a1e0::/48"]
    subgraph MOBILE["持ち歩く端末"]
      direction LR
      %% 宣言の順で並びを決めている理由は前の図のMOBILEに書いている。
      %% 描かれる順はcreep、paint、lacquer。
      paint@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/android.svg", label: "paint", pos: "b", h: 32, constraint: "on" }
      lacquer@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/android.svg", label: "lacquer", pos: "b", h: 32, constraint: "on" }
      creep@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "creep", pos: "b", h: 40, constraint: "on" }
    end
    museproxy@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/muse.svg", label: "muse<br/>Museのtailnet用プロキシ", pos: "b", h: 32, constraint: "on" }
    subgraph SEM["seminar"]
      seminar@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "seminar<br/>NixOS", pos: "b", h: 40, constraint: "on" }
      cfd@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/cloudflare.svg", label: "cloudflared", pos: "b", h: 24, constraint: "on" }
      subgraph SEMCT["NixOS Container"]
        ynspise@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "ynspise<br/>NixOS", pos: "b", h: 40, constraint: "on" }
      end
      seminar -- "コンテナとして動かす" --> SEMCT
    end
    subgraph DESK["デスクトップPC"]
      direction LR
      %% 宣言の順で並びを決めている理由は前の図のMOBILEに書いている。
      %% 描かれる順はbullet、ssd0086、ssd0086-wsl。
      ssd@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/windows.svg", label: "ssd0086<br/>Windows Work", pos: "b", h: 40, constraint: "on" }
      ssdwsl@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "ssd0086-wsl<br/>WSL2のNixOS", pos: "b", h: 40, constraint: "on" }
      bullet@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "bullet<br/>NixOS", pos: "b", h: 40, constraint: "on" }
    end
  end

  %% 線のIDの書き方は前の図に書いている。
  user user_cf@--> cf
  cf cf_cfd@-- "seminarから外向きに張ったトンネル" --> cfd
  musevm musevm_museproxy@-- "HTTP CONNECT" --> museproxy
  museproxy museproxy_ynspise@-- "ssh" --> ynspise
  ts ts_tn@-. "鍵と経路の配布<br/>直接届かない時の中継" .- TN
  MOBILE mobile_seminar@-. "外出時のexit node" .-> seminar
  seminar seminar_desk@-- "自宅LANでWake-on-LAN" --> DESK

  classDef internet stroke:#e5484d,stroke-width:2px
  classDef tailnet stroke:#0090ff,stroke-width:2px
  classDef lan stroke:#f76b15,stroke-width:2px
  class user_cf,cf_cfd,musevm_museproxy,ts_tn internet
  class museproxy_ynspise,mobile_seminar tailnet
  class seminar_desk lan

  %% ロゴに白い背景を敷く理由は最初の図に書いている。
  classDef logo fill:#ffffff,stroke:#cccccc
  class musevm,ts,cf,paint,lacquer,creep,museproxy,seminar,cfd,ynspise,ssd,ssdwsl,bullet logo
```

- Cloudflare Tunnelはseminarのcloudflaredが外向きに繋ぐので、
  自宅のルータで待ち受けを開けずにインターネットへ公開できます。
  公開している名前は`nixos/host/seminar/cloudflare-tunnel.nix`にあります
- tailnetの端末は、
  infra.ncaq.netの`tailscale/device.tf`で承認したものだけです。
  NixOSのホストは全て参加していて(`nixos/core/tailscale.nix`)、
  SSD0086はWindowsとWSL2のNixOSが別の端末として参加しています。
  pristineは参加していません
- MuseのVM自体はtailnetに参加しておらず、
  ランタイムのtailnet用プロキシ(tailnetの端末の`muse`)へHTTP CONNECTで繋いで、
  ynspiseへsshで入ります。
  経路は`home/muse/ynspise.nix`と`pkgs/muse-tunnel-connect`にあります
- 持ち歩く端末は外出先でseminarをexit nodeにします。
  creepは`nixos/laptop/tailscale-exit-node.nix`が自動で切り替え、
  Androidは必要な時に手で切り替えます。
  広告は`nixos/host/seminar/tailscale-exit-node.nix`にあります
- seminarは常時稼働していてtailnetからいつでも入れるので、
  外出先からデスクトップPCを使う時は、
  seminarからWake-on-LANのmagic packetを送って電源を入れます
  (`nixos/host/seminar/wake-on-lan.nix`)。
  起動するOSはデスクトップPCのブートの選択で決まります

## 入口と公開範囲

サービスがどの入口から使えるかの図です。
マシンの中の枠は、
サービスをどこから使えるかで分けています。

```mermaid
flowchart TB
  subgraph IN["入口"]
    direction LR
    cf@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/cloudflare.svg", label: "Cloudflare Tunnel<br/>*.ncaq.net<br/>インターネットから", pos: "b", h: 32, constraint: "on" }
    tss@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/tailscale.svg", label: "Tailscale Services<br/>svc:*<br/>tailnetから", pos: "b", h: 32, constraint: "on" }
    tsdirect@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/tailscale.svg", label: "ホストのアドレス<br/>tailnetから", pos: "b", h: 32, constraint: "on" }
    lan@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/router.svg", label: "ホストのアドレス<br/>自宅LANから", pos: "b", h: 32, constraint: "on" }
  end

  subgraph SEM["seminar"]
    subgraph PUB["Tunnelだけ"]
      direction LR
      forgejo@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/forgejo.svg", label: "forgejo<br/>web、git、LFS", pos: "b", h: 32, constraint: "on" }
      mcp@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/mcp.svg", label: "mcp-nixos<br/>microVM", pos: "b", h: 32, constraint: "on" }
      hass@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/home-assistant.svg", label: "home-assistant", pos: "b", h: 32, constraint: "on" }
    end
    subgraph BOTH["Tunnelとtailnetの両方"]
      subgraph BOTHSVC["Tailscale Services"]
        direction LR
        n3pub@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "niks3-public", pos: "b", h: 32, constraint: "on" }
        n3priv@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "niks3-private", pos: "b", h: 32, constraint: "on" }
        stal@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/stalwart.svg", label: "stalwart-mcp", pos: "b", h: 32, constraint: "on" }
      end
      garage@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/garage.svg", label: "garage<br/>S3", pos: "b", h: 32, constraint: "on" }
    end
    subgraph TSO["tailnetだけ"]
      subgraph TSOSVC["Tailscale Services"]
        direction LR
        owui@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/open-webui.svg", label: "open-webui", pos: "b", h: 32, constraint: "on" }
        ollamaF@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/ollama.svg", label: "ollama<br/>bulletを優先", pos: "b", h: 32, constraint: "on" }
        ollamaS@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/ollama.svg", label: "ollama-seminar", pos: "b", h: 32, constraint: "on" }
        irodori["irodori<br/>音声合成"]
      end
      subgraph TSOPORT["ホストのポート"]
        direction LR
        samba@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/samba.svg", label: "samba<br/>:445", pos: "b", h: 32, constraint: "on" }
        forgejossh@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/forgejo.svg", label: "forgejoのssh<br/>:2222", pos: "b", h: 32, constraint: "on" }
        ynspisessh@{ img: "https://media.githubusercontent.com/media/ncaq/dotfiles/master/docs/logo/openssh.png", label: "ynspiseの<br/>ssh、mosh", pos: "b", h: 32, constraint: "on" }
      end
    end
    subgraph TSLAN["tailnetと自宅LANの両方"]
      direction LR
      whisper["faster-whisper<br/>:10300"]
      semssh@{ img: "https://media.githubusercontent.com/media/ncaq/dotfiles/master/docs/logo/openssh.png", label: "ssh、mosh", pos: "b", h: 32, constraint: "on" }
    end
  end

  subgraph BUL["bullet"]
    subgraph BULTSO["tailnetだけ"]
      subgraph BULSVC["Tailscale Services"]
        direction LR
        ollamaB@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/ollama.svg", label: "ollama-bullet", pos: "b", h: 32, constraint: "on" }
        comfy@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/comfyui.svg", label: "comfyui", pos: "b", h: 32, constraint: "on" }
      end
      bulssh@{ img: "https://media.githubusercontent.com/media/ncaq/dotfiles/master/docs/logo/openssh.png", label: "ssh、mosh", pos: "b", h: 32, constraint: "on" }
    end
  end

  %% 線のIDの書き方は最初の図に書いている。
  cf cf_pub@-- "seminarのcloudflaredが<br/>外向きに張ったトンネル" --> PUB
  cf cf_both@--> BOTH
  %% tailnetからの線の中でgarageへの線を最初に宣言する。
  %% 最後に宣言すると、入口が右に寄って線の交差が増える。
  tsdirect tsdirect_garage@-- "exit node経由で<br/>Caddyへ" --> garage
  tss tss_bothsvc@--> BOTHSVC
  tss tss_tsosvc@--> TSOSVC
  tss tss_bulsvc@--> BULSVC
  tsdirect tsdirect_tsoport@--> TSOPORT
  tss tss_whisper@--> whisper
  tsdirect tsdirect_semssh@--> semssh
  tsdirect tsdirect_bulssh@--> bulssh
  %% bulletをseminarの下の段へ置くための見えない線。
  %% 無いとbulletが入口とseminarの間に挟まり、seminarへの線と交差する。
  SEM ~~~ BUL
  lan lan_tslan@--> TSLAN

  classDef internet stroke:#e5484d,stroke-width:2px
  classDef tailnet stroke:#0090ff,stroke-width:2px
  classDef lan stroke:#f76b15,stroke-width:2px
  class cf_pub,cf_both internet
  class tsdirect_garage,tss_bothsvc,tss_tsosvc,tss_bulsvc,tss_whisper,tsdirect_tsoport,tsdirect_semssh,tsdirect_bulssh tailnet
  class lan_tslan lan

  %% ロゴに白い背景を敷く理由は最初の図に書いている。
  classDef logo fill:#ffffff,stroke:#cccccc
  class cf,tss,tsdirect,lan,forgejo,mcp,n3pub,n3priv,stal,garage,owui,hass,ollamaF,ollamaS,semssh,samba,forgejossh,ynspisessh,ollamaB,comfy,bulssh logo
```

- Cloudflare Tunnelの名前と転送先は`nixos/host/seminar/cloudflare-tunnel.nix`に、
  WAFなどの名前ごとの設定はinfra.ncaq.netの`cloudflare/seminar_*.tf`にあります
- Tailscale Servicesは各ホストの`local.tailscaleServe`が広告して(`nixos/core/tailscale-serve.nix`)、
  infra.ncaq.netの`tailscale/service.tf`が定義と承認をします。
  HTTPのServiceは、裏で待ち受けるポートは公開せず、80と443だけを受けます
- niks3は、
  tailnetからは全権限を持つ静的なAPIトークンで使い、
  インターネットからはOIDCで認証したGitHub Actionsのワークフローだけが書き込めます。
  静的なAPIトークンはTunnelの入口で拒否しています(`nixos/host/seminar/niks3.nix`)
- garageはTailscale Serviceではありませんが、
  seminarをexit nodeにしている端末からはCaddyの内部の経路で届きます。
  seminarが`garage.ncaq.net`をCaddyのアドレスへ向けていて(`nixos/host/seminar/caddy.nix`)、
  そのアドレスをexit nodeの経路と一緒に広告しているためです(`nixos/host/seminar/tailscale-exit-node.nix`)
- sshとmoshは全てのホストがtailnetから受け付けます(`nixos/core/ssh.nix`)。
  サーバは自宅LANからも受け付けます(`nixos/server/ssh.nix`)。
  ynspiseはseminarの上のコンテナですが独立したホストなので、
  seminarのアドレスではなくynspise自身のtailnetのアドレスで受け付けます
- sambaはtailnetからだけ受け付けます(`nixos/host/seminar/samba.nix`)
- 音声を文字に起こすfaster-whisperは、HTTPではないWyomingプロトコルなので、
  Tailscale Servicesでも443番ではなく10300番で受けます。
  自宅LANからはホストの同じ番号のポートで受け付けて、mDNSでも広告します(`nixos/host/seminar/faster-whisper.nix`)
- Cloudflare Tunnelはhttpsの1回の転送量の制限が厳しいので、
  forgejoはsshでもcloneやpushができるようにしています。
  sshはtailnetからだけ受け付けて、
  `ssh.forgejo.ncaq.net`はseminarのtailnetのアドレスを指します(`nixos/host/seminar/forgejo.nix`)

## seminarの中身

seminarの中のサービスが、
互いにどう繋がっているかの図です。
入口からの経路は前の図に描いています。

```mermaid
flowchart LR
  subgraph SEM["seminar"]
    subgraph APP["サービス"]
      direction LR
      forgejo@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/forgejo.svg", label: "forgejo", pos: "b", h: 32, constraint: "on" }
      subgraph NIKS3["niks3"]
        direction LR
        n3pub@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "niks3-public", pos: "b", h: 32, constraint: "on" }
        n3priv@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "niks3-private", pos: "b", h: 32, constraint: "on" }
      end
      owui@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/open-webui.svg", label: "open-webui", pos: "b", h: 32, constraint: "on" }
      hass@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/home-assistant.svg", label: "home-assistant", pos: "b", h: 32, constraint: "on" }
      stal@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/stalwart.svg", label: "stalwart-mcp", pos: "b", h: 32, constraint: "on" }
    end
    subgraph BUILD["キャッシュへ登録する側"]
      direction LR
      runner@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/github-actions.svg", label: "github-runner", pos: "b", h: 32, constraint: "on" }
      ynspise@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/nixos.svg", label: "ynspise", pos: "b", h: 32, constraint: "on" }
    end
    caddy@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/caddy.svg", label: "Caddy :443<br/>vethのホスト側アドレスだけ", pos: "b", h: 32, constraint: "on" }
    ollamaS@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/ollama.svg", label: "ollama", pos: "b", h: 32, constraint: "on" }
    whisper["faster-whisper"]
    irodori["irodori<br/>音声合成"]
    embedding["embedding<br/>llama.cpp"]
    subgraph DATA["データ"]
      direction LR
      pg@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/postgresql.svg", label: "postgresql<br/>Unixソケットだけ", pos: "b", h: 32, constraint: "on" }
      garage@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/garage.svg", label: "garage<br/>S3", pos: "b", h: 32, constraint: "on" }
    end
  end

  subgraph NET["インターネット"]
    thundermail@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/thundermail.svg", label: "Thundermail", pos: "b", h: 32, constraint: "on" }
  end

  subgraph BUL["bullet"]
    ollamaB@{ img: "https://raw.githubusercontent.com/ncaq/dotfiles/master/docs/logo/ollama.svg", label: "ollama", pos: "b", h: 32, constraint: "on" }
  end

  forgejo & NIKS3 & owui & hass & ynspise -- "peer認証" --> pg
  forgejo -- "S3" --> garage
  NIKS3 -- "S3<br/>garage.ncaq.net" --> caddy
  runner -- "キャッシュの登録" --> caddy
  ynspise --> caddy
  caddy --> garage & NIKS3
  hass -- "Wyoming" --> whisper
  hass -- "OpenAI互換のAPI" --> irodori
  owui -- "OpenAI互換のAPI" --> embedding
  %% 線のIDの書き方は最初の図に書いている。
  owui owui_ollamaB@-- "bulletを優先" --> ollamaB
  owui owui_ollamaS@-. "フォールバック" .-> ollamaS
  hass hass_ollamaB@-- "bulletを優先" --> ollamaB
  hass hass_ollamaS@-. "フォールバック" .-> ollamaS
  stal stal_thundermail@-- "JMAP" --> thundermail

  classDef internet stroke:#e5484d,stroke-width:2px
  classDef tailnet stroke:#0090ff,stroke-width:2px
  class stal_thundermail internet
  %% seminar自身のollamaへもTailscale Service経由で繋ぐので、フォールバックも青にする。
  class owui_ollamaB,owui_ollamaS,hass_ollamaB,hass_ollamaS tailnet

  %% ロゴに白い背景を敷く理由は最初の図に書いている。
  classDef logo fill:#ffffff,stroke:#cccccc
  class forgejo,n3pub,n3priv,owui,hass,stal,runner,ynspise,caddy,ollamaS,pg,garage,thundermail,ollamaB logo
```

- PostgreSQLはコンテナで動かしていて、
  クライアントごとの中継のUnixソケットへpeer認証で繋ぎます(`nixos/host/seminar/postgresql.nix`)
- garageのバケットとS3のキーは、
  使うコンテナごとに`garage-setup`が用意します(`nixos/host/seminar/garage-bucket.nix`)
- ホストのCaddyは、
  コンテナとmicroVMとホスト自身がgarageとniks3へ繋ぐ時に、
  Cloudflare Tunnelを経由しないための中継です(`nixos/host/seminar/caddy.nix`)。
  seminarをexit nodeにしているtailnetの端末も、
  このCaddyを通してgarageへ繋ぎます。
  forgejoはgarageへ直接繋ぎます
- open-webuiとhome-assistantは、
  前段のCaddyでbulletのollamaを優先して、
  繋がらなければseminarのollamaへ回します(`nixos/host/seminar/ollama-failover.nix`)。
  どちらもTailscale Service経由で繋ぎます。
  tailnetの端末からは、同じCaddyをTailscale Serviceの`svc:ollama`で使えます
- open-webuiのRAGの埋め込みは、
  ollamaではなくseminarのGPUで動く専用のサーバで行います(`nixos/host/seminar/embedding.nix`)
- 他のサービスと繋がらないmcp-nixosとsambaは描いていません
- home-assistantが繋ぐ家電やクラウドのサービスは描いていません。
  自宅LANの機器へは、ホストを経由せずにmacvlanで直に繋ぎます(`nixos/host/seminar/home-assistant/matter.nix`)。
  IPv4ではインターネットへもそこから出ます(`nixos/host/seminar/home-assistant/lan-ipv4.nix`)
- 監視は描いていません。
  監視のデーモンが各サービスへ繋ぐのは当然のことで、
  描いても線が増えるだけだからです
