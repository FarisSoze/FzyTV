import Foundation

/// Arabic names for the clubs in the picker competitions (ESPN display name -> Arabic). Same table as Windows (club_names.dart).
/// Matched on the whole name first, then on a name that starts with the key plus a space ("Neom SC").
/// Each Arabic name belongs to one club, so "Shabab Al Ahli" never reads as "الأهلي".
let clubArabicNames: [String: String] = [
  // Roshn Saudi League + King's Cup
  "Abha": "أبها", "Al Ahli": "الأهلي", "Al Diriyah": "الدرعية", "Al Ettifaq": "الاتفاق", "Al Faisaly": "الفيصلي",
  "Al Fateh": "الفتح", "Al Fayha": "الفيحاء", "Al Hazem": "الحزم", "Al Hilal": "الهلال", "Al Ittihad": "الاتحاد",
  "Al Khaleej": "الخليج", "Al Kholood": "الخلود", "Al Nassr": "النصر", "Al Qadsiah": "القادسية", "Al Riyadh": "الرياض",
  "Al Shabab": "الشباب", "Al Taawoun": "التعاون", "Neom": "نيوم", "Al Okhdood": "الأخدود", "Al Orobah": "العروبة",
  "Al Raed": "الرائد", "Al Wehda": "الوحدة", "Damac": "ضمك", "Al Najma": "النجمة", "Al Adalah": "العدالة",
  "Al Anwar": "الأنوار", "Al Bukayriyah": "البكيرية", "Al Jabalain": "الجبلين", "Al Tai": "الطائي", "Al Ula": "العلا",
  "Al Zulfi": "الزلفي", "Jeddah": "جدة",
  // AFC Champions League
  "Al Ain": "العين", "Al Sadd": "السد", "Al Wasl": "الوصل", "Al-Gharafa": "الغرافة", "Al-Quwa Al-Jawiya": "القوة الجوية",
  "Al-Shamal": "الشمال", "Shabab Al Ahli": "شباب الأهلي", "Beijing Guoan": "بكين غوان", "Buriram United": "بوريرام يونايتد",
  "Cong An Ha Noi": "كونغ آن هانوي", "Daejeon Hana Citizen": "دايجون هانا سيتيزن", "Esteghlal": "استقلال طهران",
  "Gamba Osaka": "غامبا أوساكا", "Jeonbuk Hyundai Motors": "جونبوك هيونداي", "Johor Darul Ta'zim": "جوهور دار التعظيم",
  "Kashima Antlers": "كاشيما أنتلرز", "Kashiwa Reysol": "كاشيوا ريسول", "Kyoto Sanga": "كيوتو سانغا",
  "Neftchi Fergana": "نفتشي فرغانة", "Newcastle Jets": "نيوكاسل جتس", "Pakhtakor": "باختاكور", "Pohang Steelers": "بوهانغ ستيلرز",
  "Port FC": "بورت التايلندي", "Ratchaburi": "راتشابوري", "Shanghai Port": "شنغهاي بورت", "Tractor": "تراكتور",
  "Vissel Kobe": "فيسيل كوبي",
  // Premier League
  "AFC Bournemouth": "بورنموث", "Arsenal": "آرسنال", "Aston Villa": "أستون فيلا", "Brentford": "برينتفورد",
  "Brighton & Hove Albion": "برايتون", "Burnley": "بيرنلي", "Chelsea": "تشيلسي", "Coventry City": "كوفنتري سيتي",
  "Crystal Palace": "كريستال بالاس", "Everton": "إيفرتون", "Fulham": "فولهام", "Hull City": "هال سيتي",
  "Ipswich Town": "إيبسويتش تاون", "Leeds United": "ليدز يونايتد", "Leicester City": "ليستر سيتي", "Liverpool": "ليفربول",
  "Manchester City": "مانشستر سيتي", "Manchester United": "مانشستر يونايتد", "Newcastle United": "نيوكاسل يونايتد",
  "Nottingham Forest": "نوتنغهام فورست", "Southampton": "ساوثهامبتون", "Sunderland": "سندرلاند",
  "Tottenham Hotspur": "توتنهام", "West Ham United": "وست هام يونايتد", "Wolverhampton Wanderers": "وولفرهامبتون",
  // La Liga
  "Alavés": "ألافيس", "Athletic Club": "أتلتيك بلباو", "Atlético Madrid": "أتلتيكو مدريد", "Barcelona": "برشلونة",
  "Celta Vigo": "سيلتا فيغو", "Deportivo": "ديبورتيفو لا كورونيا", "Elche": "إلتشي", "Espanyol": "إسبانيول",
  "Getafe": "خيتافي", "Girona": "جيرونا", "Levante": "ليفانتي", "Mallorca": "مايوركا", "Málaga": "ملقة",
  "Osasuna": "أوساسونا", "Racing Santander": "راسينغ سانتاندير", "Rayo Vallecano": "رايو فاييكانو",
  "Real Betis": "ريال بيتيس", "Real Madrid": "ريال مدريد", "Real Oviedo": "ريال أوفييدو", "Real Sociedad": "ريال سوسيداد",
  "Sevilla": "إشبيلية", "Valencia": "فالنسيا", "Villarreal": "فياريال",
  // Serie A
  "AC Milan": "ميلان", "AS Roma": "روما", "Atalanta": "أتالانتا", "Bologna": "بولونيا", "Cagliari": "كالياري",
  "Como": "كومو", "Cremonese": "كريمونيزي", "Fiorentina": "فيورنتينا", "Frosinone": "فروزينوني", "Genoa": "جنوى",
  "Internazionale": "إنتر ميلان", "Juventus": "يوفنتوس", "Lazio": "لاتسيو", "Lecce": "ليتشي", "Monza": "مونزا",
  "Napoli": "نابولي", "Parma": "بارما", "Pisa": "بيزا", "Sassuolo": "ساسولو", "Torino": "تورينو", "Udinese": "أودينيزي",
  "Venezia": "فينيسيا", "Hellas Verona": "هيلاس فيرونا",
  // Ligue 1
  "AJ Auxerre": "أوكسير", "AS Monaco": "موناكو", "Angers": "أنجيه", "Brest": "بريست", "Le Havre AC": "لوهافر",
  "Le Mans": "لومان", "Lens": "لانس", "Lille": "ليل", "Lorient": "لوريان", "Lyon": "ليون", "Marseille": "مارسيليا",
  "Metz": "ميتز", "Nantes": "نانت", "Nice": "نيس", "Paris FC": "باريس إف سي", "Paris Saint-Germain": "باريس سان جيرمان",
  "Stade Rennais": "رين", "Strasbourg": "ستراسبورغ", "Toulouse": "تولوز", "Troyes": "تروا",
  // Bundesliga
  "1. FC Union Berlin": "يونيون برلين", "1. FC Heidenheim 1846": "هايدنهايم", "Bayer Leverkusen": "باير ليفركوزن",
  "Bayern Munich": "بايرن ميونخ", "Borussia Dortmund": "بوروسيا دورتموند", "Borussia Mönchengladbach": "بوروسيا مونشنغلادباخ",
  "Eintracht Frankfurt": "آينتراخت فرانكفورت", "FC Augsburg": "أوغسبورغ", "FC Cologne": "كولن", "Hamburg SV": "هامبورغ",
  "Mainz": "ماينز", "RB Leipzig": "لايبزيغ", "SC Freiburg": "فرايبورغ", "SC Paderborn 07": "بادربورن",
  "SV Elversberg": "إلفرسبيرغ", "Schalke 04": "شالكه", "St. Pauli": "سانت باولي", "TSG Hoffenheim": "هوفنهايم",
  "VfB Stuttgart": "شتوتغارت", "VfL Wolfsburg": "فولفسبورغ", "Werder Bremen": "فيردر بريمن",
  // Other Champions League / Europa League regulars
  "AEK Athens": "أيك أثينا", "AZ Alkmaar": "ألكمار", "Ajax Amsterdam": "أياكس", "Anderlecht": "أندرلخت", "Benfica": "بنفيكا",
  "Besiktas": "بشكتاش", "Bodo/Glimt": "بودو غليمت", "Celtic": "سلتيك", "Club Brugge": "كلوب بروج",
  "Dinamo Zagreb": "دينامو زغرب", "FC Porto": "بورتو", "Fenerbahce": "فنربخشة", "Feyenoord Rotterdam": "فينورد",
  "Galatasaray": "غلطة سراي", "Olympiacos": "أولمبياكوس", "PSV Eindhoven": "آيندهوفن", "RB Salzburg": "سالزبورغ",
  "Rangers": "رينجرز", "Shakhtar Donetsk": "شاختار دونيتسك", "Slavia Prague": "سلافيا براغ", "Sparta Prague": "سبارتا براغ",
  "Sporting CP": "سبورتينغ لشبونة"
]
