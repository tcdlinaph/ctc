# XiaoCha 8-in-1 — Multi-Protocol Proxy + Per-Protocol Traffic Limit

Mihomo (Clash.Meta) Core အခြေခံ Multi-Protocol Proxy Server (8-in-1) ဖြစ်ပြီး Protocol တစ်ခုချင်းစီအလိုက် **GB ပမာဏ ကန့်သတ်နိုင်သည့်စနစ် (Menu 14)** တစ်ပါတည်း ပါဝင်ပါသည်။

## 🚀 One-Click Install

VPS Terminal (root) တွင် အောက်ပါ Command ကို Copy ယူပြီး Paste ချ၍ Run လိုက်ပါ-

```bash
curl -fsSL https://githubusercontent.com -o xiaocha.sh && chmod +x xiaocha.sh && bash xiaocha.sh install
```

## 📖 အသုံးပြုပုံ (Management Menu)
Install ပြီးပါက Terminal တွင် အချိန်မရွေး **`xc`** ဟု ရိုက်ထည့်ပြီး Menu ဖွင့်နိုင်ပါသည်-
- **`1 - 13`**: မူရင်း XiaoCha 8-in-1 လုပ်ဆောင်ချက်များ (View Nodes, Change Ports, Argo Tunnel, BBR, Protocol Management စသည်)
- **`14) Traffic Limit (Per-Protocol GB)`**: VLESS, Shadowsocks, Hysteria2 စသည့် Protocol တစ်ခုချင်းစီကို စိတ်ကြိုက် GB ကန့်သတ်ခြင်း (`0` = Unlimited)၊ Usage ကြည့်ရှုခြင်းနှင့် `0 GB` ပြန်ချခြင်း (Reset)။
