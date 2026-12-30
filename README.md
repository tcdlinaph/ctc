# XiaoCha 8-in-1 + Per-Protocol Traffic Limit (Menu 14)

Mihomo (Clash.Meta) Core အခြေခံ Multi-Protocol Proxy Server (8-in-1) နှင့် Protocol တစ်ခုချင်းစီအလိုက် **GB ပမာဏ ကန့်သတ်နိုင်သည့်စနစ် (Menu 14)** ဖြစ်ပါသည်။

---

## 🚀 One-Click Install

### အဆင့် (၁) — XiaoCha 8-in-1 Install လုပ်ရန်
VPS Terminal (root) တွင် အောက်ပါ Command ကို Copy ယူပြီး Run ပါ-

```bash
curl -fsSL https://raw.githubusercontent.com/tcdlinaph/ctc/refs/heads/main/install-a -o xiaocha.sh && chmod +x xiaocha.sh && bash xiaocha.sh install
```

### အဆင့် (၂) — Menu 14 (Per-Protocol GB Limit) ထည့်သွင်းရန်
Install ပြီးသွားပါက အောက်ပါ Command ကို ထပ်မံ Run ပါ-

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tcdlinaph/ctc/refs/heads/main/xiaocha.sh)
```

---

## 📖 အသုံးပြုပုံ (Management Menu)
1. Terminal တွင် **`xc`** ဟု ရိုက်ထည့်ပြီး Management Menu ကို ဖွင့်ပါ။
2. **`14) Traffic Limit (Per-Protocol GB)`** ကို ရွေးချယ်ပါ။
3. VLESS, Shadowsocks-2022, Hysteria2 စသည့် Protocol တစ်ခုချင်းစီကို စိတ်ကြိုက် GB ပမာဏ သတ်မှတ်နိုင်ပါသည် (`0` ထားပါက Unlimited ဖြစ်ပါမည်)။
4. သတ်မှတ် GB ပြည့်သွားပါက ထို Protocol တစ်ခုတည်း၏ Port ကို အလိုအလျောက် ပိတ်ပေးမည်ဖြစ်ပြီး Menu 14 ထဲမှ **Reset** ပြန်ချ၍ Port ပြန်ဖွင့်နိုင်ပါသည်။
