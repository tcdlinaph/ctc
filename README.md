# XiaoCha 8-in-1 — Per-Protocol Traffic Limit Add-on

XiaoCha (`xc`) Multi-Protocol Proxy Server အတွက် Protocol တစ်ခုချင်းစီအလိုက် GB ပမာဏ ကန့်သတ်နိုင်သည့် **Menu 14) Traffic Limit (Per-Protocol GB)** ထည့်သွင်းပေးသော Script ဖြစ်ပါသည်။

## ✨ အဓိက လုပ်ဆောင်ချက်များ (Features)
- **Protocol အလိုက် GB သတ်မှတ်နိုင်ခြင်း:** VLESS, VMess, Shadowsocks-2022, Hysteria2, TUIC, AnyTLS, NaiveProxy, Sudoku v2 စသည့် Protocol ၈ မျိုးလုံးကို တစ်ခုချင်းစီ စိတ်ကြိုက် GB ကန့်သတ်နိုင်ပါသည် (`0` ထားပါက Unlimited ဖြစ်ပါမည်)။
- **GB ပြည့်လျှင် အလိုအလျောက် ပိတ်ပေးခြင်း:** Background Service (`xiaocha-quota`) မှ ၁၅ စက္ကန့်တစ်ကြိမ် Data Usage ကို စစ်ဆေးပေးပြီး သတ်မှတ် GB ပြည့်သွားသော Protocol တစ်ခုတည်း၏ Port ကိုသာ `iptables` မှ အလိုအလျောက် ပိတ်ပစ်ပါမည်။ ကျန် Protocol များ ပုံမှန်ဆက်အလုပ်လုပ်နေပါမည်။
- **Usage စစ်ဆေးခြင်းနှင့် Reset ချခြင်း:** Protocol အလိုက် လက်ရှိသုံးစွဲထားသော GB စာရင်းကို ကြည့်ရှုနိုင်ပြီး `0 GB` ပြန်ချ (Reset) ကာ Port ပြန်ဖွင့်ပေးနိုင်ပါသည်။

---

## 🚀 One-Click Install (တစ်ချက်နှိပ် ထည့်သွင်းနည်း)

VPS Terminal (root) တွင် အောက်ပါ Command ကို Copy ယူပြီး Paste ချ၍ Run လိုက်ပါ (ရှိပြီးသား Proxy Key နှင့် Port များ မပျက်စီးပါ)-

```bash
bash <(curl -fsSL https://githubusercontent.com)
```

---

## 📖 အသုံးပြုပုံ (Usage)
1. Install လုပ်ပြီးပါက Terminal တွင် **`xc`** ဟု ရိုက်ထည့်ပါ။
2. Menu ထဲတွင် အသစ်တိုးလာသော **`14) Traffic Limit (Per-Protocol GB)`** ကို ရွေးချယ်ပါ။
3. မိမိကန့်သတ်လိုသော Protocol နံပါတ် (`1-8`) ကို ရွေးပြီး GB ပမာဏ ရိုက်ထည့်ပါ။
4. GB ပြည့်၍ `BLOCKED` ဖြစ်သွားပါက Menu 14 ထဲမှ **Reset** ရွေးချယ်ပြီး `0 GB` ပြန်ချကာ Port ပြန်ဖွင့်နိုင်ပါသည်။
