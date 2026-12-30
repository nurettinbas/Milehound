#!/usr/bin/env python3
"""Adds the Apple Intelligence feature strings (EN + TR) to Localizable.xcstrings.

Textual insert so Xcode's formatting of the existing catalog stays untouched.
Keys already in the catalog are skipped, so the script is safe to re-run.
"""
import json
import pathlib

CATALOG = pathlib.Path(__file__).resolve().parent.parent / "Milehound" / "Localizable.xcstrings"

STRINGS = {
    # Trip titles (TripTitleBuilder): purpose, never the route
    "trip.title.to_work": ("To work", "İşe gidiş"),
    "trip.title.to_home": ("Home from work", "Eve dönüş"),
    "trip.title.business": ("Business trip", "İş yolculuğu"),
    "trip.title.long_drive": ("Long drive", "Uzun yol"),
    "trip.title.loop": ("Round trip", "Tur"),
    "trip.title.weekend": ("Weekend trip", "Hafta sonu yolculuğu"),
    "trip.title.morning": ("Morning trip", "Sabah yolculuğu"),
    "trip.title.afternoon": ("Afternoon trip", "Öğleden sonra yolculuğu"),
    "trip.title.evening": ("Evening trip", "Akşam yolculuğu"),
    "trip.title.night": ("Night trip", "Gece yolculuğu"),
    "trip.title.field": ("Title", "Başlık"),
    "trip.title.field.placeholder": ("Automatic: %@", "Otomatik: %@"),
    "trip.title.field.hint": (
        "Leave empty for an automatic title.",
        "Otomatik başlık için boş bırak.",
    ),
    "display_reading.odometer.miles_converted": (
        "The display shows miles; the value is converted to km.",
        "Gösterge mil gösteriyor; değer km'ye çevrildi.",
    ),
    # Weekly digest: Trips row line, Monday notification, setting
    "trips.digest.trips": ("Trips: %1$@ (week before: %2$@)", "Yolculuk: %1$@ (önceki hafta: %2$@)"),
    "trips.digest.fuel": ("Fuel: %@", "Yakıt: %@"),
    "weekly.notification.title": ("Your week on the road", "Geçen haftan yolda"),
    "weekly.notification.body.locked": (
        "Your weekly summary is ready.",
        "Haftalık özetin hazır.",
    ),
    "settings.weekly_digest.toggle": ("Weekly Summary Notification", "Haftalık Özet Bildirimi"),
    "settings.weekly_digest.footer": (
        "Every Monday at 09:00: trips, distance, and estimated fuel of the week before. With App Lock on, the lock screen shows no numbers.",
        "Her Pazartesi 09:00'da: geçen haftanın yolculukları, mesafesi ve tahmini yakıtı. Uygulama kilidi açıksa kilit ekranında rakam görünmez.",
    ),
    # Ask panel: months, commute, trip cost, follow-ups
    "query.scope.commute": ("commute", "işe gidip gelme"),
    "query.scope.business": ("business trips", "iş yolculukları"),
    "query.answer.trip_cost": (
        "Trip fuel cost (%1$@): %2$@ for %3$@ trips, %4$@.",
        "Yolculuk yakıt maliyeti (%1$@): %3$@ yolculuk, %4$@, toplam %2$@.",
    ),
    "query.answer.trip_cost.setup": (
        "Set a fuel price and your vehicle's consumption to estimate trip costs.",
        "Yolculuk maliyetini tahmin etmek için yakıt fiyatını ve aracının tüketimini gir.",
    ),
    "query.answer.scope_empty": ("No trips found (%@).", "Yolculuk bulunamadı (%@)."),
    "query.basis.saved_places": (
        "Counted from trips between your saved Home and Work.",
        "Kaydettiğin Ev ile İş arasındaki yolculuklar sayıldı.",
    ),
    "query.basis.business_category": (
        "No saved Home and Work, so trips in the Business category were counted.",
        "Kayıtlı Ev ve İş yerin olmadığı için İş kategorisindeki yolculuklar sayıldı.",
    ),
    "query.hint.add_home_work": (
        "Save your Home and Work places to count commutes.",
        "İşe gidip gelmeyi saymak için Ev ve İş yerlerini kaydet.",
    ),
    "assistant.add_places": ("Add Places", "Yer Ekle"),
    "assistant.placeholder.follow_up": ("Ask a follow-up, e.g. What about February?", "Devam sorusu sor, ör. Peki Şubat'ta?"),
    "assistant.context.reset": ("Start a New Question", "Yeni Soruya Başla"),
    "assistant.example.commute_cost": ("What did my commute cost last month?", "Geçen ay işe gidip gelmek kaça mal oldu?"),
    "query.topic.distance": ("Distance", "Mesafe"),
    "query.topic.tripCount": ("Trips", "Yolculuk sayısı"),
    "query.topic.expenseTotal": ("Spending", "Harcama"),
    "query.topic.expenseByCategory": ("Spending by category", "Kategoriye göre harcama"),
    "query.topic.expenseCategoryShare": ("Category share", "Kategori payı"),
    "query.topic.fuelSpend": ("Fuel spending", "Yakıt harcaması"),
    "query.topic.costPerKm": ("Cost per km", "Km başı maliyet"),
    "query.topic.compareToPreviousPeriod": ("Compared with before", "Önceki dönemle kıyas"),
    "query.topic.topCategory": ("Biggest category", "En büyük kalem"),
    "query.topic.monthForecast": ("Month-end forecast", "Ay sonu tahmini"),
    "query.topic.expenseByVehicle": ("Spending by vehicle", "Araca göre harcama"),
    "query.topic.averageMonthlySpend": ("Monthly average", "Aylık ortalama"),
    "query.topic.upcomingInstallments": ("Installments", "Taksitler"),
    "query.topic.lastFillUp": ("Last fill-up", "Son yakıt alımı"),
    "query.topic.nextService": ("Next service", "Sıradaki bakım"),
    "query.topic.fuelRange": ("Range", "Menzil"),
    "query.topic.tripCost": ("Trip cost", "Yolculuk maliyeti"),
    "intent.trip_cost.title": ("Trip Cost", "Yolculuk Maliyeti"),
    "intent.trip_cost.description": (
        "Estimated fuel cost of your trips for a period, optionally only Home and Work trips.",
        "Bir dönemdeki yolculuklarının tahmini yakıt maliyeti; istersen yalnızca Ev ve İş arası.",
    ),
    "intent.param.commute_only": ("Home and Work Only", "Yalnızca Ev ve İş"),
    # Ask panel
    "assistant.title": ("Ask Milehound", "Milehound'a Sor"),
    "assistant.entry": ("Ask", "Sor"),
    "assistant.ask": ("Ask", "Sor"),
    "assistant.close": ("Close", "Kapat"),
    "assistant.placeholder": ("How much did I spend this month?", "Bu ay ne kadar harcadım?"),
    "assistant.example.spend_month": ("How much did I spend this month?", "Bu ay ne kadar harcadım?"),
    "assistant.example.fuel_share": ("How much of it was fuel?", "Ne kadarı yakıta gitti?"),
    "assistant.example.distance_month": ("How far did I drive this month?", "Bu ay kaç km yaptım?"),
    "assistant.not_understood.title": ("I couldn't read that question", "Bu soruyu anlayamadım"),
    "assistant.not_understood.message": (
        "Ask about distance, trips, expenses, fuel, service, or range. Try one of these:",
        "Mesafe, yolculuk, masraf, yakıt, bakım veya menzil sorabilirsin. Şunlardan birini dene:",
    ),
    "assistant.show_records": ("Show Records", "Kayıtları Göster"),
    # Apple Intelligence chrome
    "intelligence.attribution": ("Written with Apple Intelligence", "Apple Intelligence ile yazıldı"),
    "intelligence.suggestion.apply": ("Apply", "Uygula"),
    "intelligence.suggestion.dismiss": ("Dismiss Suggestion", "Öneriyi Kapat"),
    "settings.intelligence.toggle": ("Apple Intelligence Suggestions", "Apple Intelligence Önerileri"),
    "settings.intelligence.footer.available": (
        "Runs on this device. Suggestions use only your Milehound records, never invent numbers, and never change anything until you tap Apply.",
        "Bu cihazda çalışır. Öneriler yalnızca Milehound kayıtlarını kullanır, sayı uydurmaz ve sen Uygula'ya dokunmadan hiçbir şeyi değiştirmez.",
    ),
    "settings.intelligence.footer.unsupported": (
        "This device or iOS version does not support Apple Intelligence. Milehound works the same without it.",
        "Bu cihaz veya iOS sürümü Apple Intelligence'ı desteklemiyor. Milehound onsuz da aynı şekilde çalışır.",
    ),
    "settings.intelligence.footer.not_enabled": (
        "Turn on Apple Intelligence in Settings to use suggestions.",
        "Önerileri kullanmak için Ayarlar'da Apple Intelligence'ı aç.",
    ),
    "settings.intelligence.footer.not_ready": (
        "Apple Intelligence is still getting ready on this device. Try again later.",
        "Apple Intelligence bu cihazda hâlâ hazırlanıyor. Daha sonra tekrar dene.",
    ),
    "settings.intelligence.footer.language": (
        "Apple Intelligence does not support the current language yet.",
        "Apple Intelligence şu anki dili henüz desteklemiyor.",
    ),
    # Siri, Shortcuts, Spotlight
    "intent.locked": ("Unlock Milehound to see this.", "Bunu görmek için Milehound'un kilidini aç."),
    "intent.category.trips": ("Trips", "Yolculuklar"),
    "intent.category.expenses": ("Expenses", "Masraflar"),
    "intent.category.vehicles": ("Vehicles", "Araçlar"),
    "intent.entity.trip": ("Trip", "Yolculuk"),
    "intent.entity.place": ("Place", "Yer"),
    "intent.trip.title": ("Title", "Başlık"),
    "intent.trip.date": ("Date", "Tarih"),
    "intent.trip.distance": ("Distance", "Mesafe"),
    "intent.trip.untitled": ("Trip", "Yolculuk"),
    "intent.param.period": ("Period", "Dönem"),
    "intent.param.expense_question": ("Question", "Soru"),
    "intent.param.expense_category": ("Expense Category", "Masraf Kategorisi"),
    "intent.expense.total": ("Total spend", "Toplam harcama"),
    "intent.expense.by_category": ("Spend by category", "Kategoriye göre harcama"),
    "intent.expense.category_share": ("Category share", "Kategori payı"),
    "intent.expense.fuel": ("Fuel spend", "Yakıt harcaması"),
    "intent.expense.cost_per_km": ("Cost per km", "Km başı maliyet"),
    "intent.expense.compare": ("Compare to previous period", "Önceki dönemle karşılaştır"),
    "intent.expense.top_category": ("Biggest category", "En büyük kalem"),
    "intent.expense.forecast": ("Month-end forecast", "Ay sonu tahmini"),
    "intent.expense.by_vehicle": ("Spend by vehicle", "Araca göre harcama"),
    "intent.expense.monthly_average": ("Monthly average", "Aylık ortalama"),
    "intent.expense.installments": ("Upcoming installments", "Yaklaşan taksitler"),
    "intent.expense.last_fill_up": ("Last fill-up", "Son yakıt alımı"),
    "intent.period_summary.title": ("Distance Driven", "Yapılan Mesafe"),
    "intent.period_summary.description": (
        "Shows how far you drove and how many trips you took in a period.",
        "Bir dönemde kaç km yol yaptığını ve kaç yolculuk yaptığını gösterir.",
    ),
    "intent.expense_query.title": ("Ask About Expenses", "Masrafları Sor"),
    "intent.expense_query.description": (
        "Answers questions about your vehicle expenses: totals, categories, fuel, cost per km, forecasts, and installments.",
        "Araç masraflarınla ilgili soruları yanıtlar: toplam, kategoriler, yakıt, km başı maliyet, tahmin ve taksitler.",
    ),
    "intent.next_service.title": ("Next Service", "Sıradaki Bakım"),
    "intent.next_service.description": (
        "Shows the next service or inspection that is due.",
        "Sıradaki bakım veya muayenenin ne zaman olduğunu gösterir.",
    ),
    "intent.fuel_range.title": ("Fuel Range", "Yakıt Menzili"),
    "intent.fuel_range.description": (
        "Estimates the fuel left in the tank and the range, from your fill-ups and trips.",
        "Dolumlarından ve yolculuklarından depoda kalan yakıtı ve menzili tahmin eder.",
    ),
    "intent.last_trip.title": ("Last Trip", "Son Yolculuk"),
    "intent.last_trip.description": ("Shows your most recent trip.", "En son yolculuğunu gösterir."),
    "intent.last_trip.dialog": ("Your last trip: %1$@, %2$@.", "Son yolculuğun: %1$@, %2$@."),
    "intent.last_trip.none": ("No trips recorded yet.", "Henüz kayıtlı yolculuk yok."),
    "intent.open_trip.title": ("Open Trip", "Yolculuğu Aç"),
    "intent.open_trip.description": ("Opens a trip in Milehound.", "Bir yolculuğu Milehound'da açar."),
    "intent.open_vehicle.title": ("Open Vehicle", "Aracı Aç"),
    "intent.open_vehicle.description": (
        "Opens a vehicle's care page in Milehound.",
        "Bir aracın bakım sayfasını Milehound'da açar.",
    ),
    # Query answers (all numbers come from the query engine)
    "query.period.today": ("today", "bugün"),
    "query.period.this_week": ("this week", "bu hafta"),
    "query.period.this_month": ("this month", "bu ay"),
    "query.period.last_month": ("last month", "geçen ay"),
    "query.period.this_year": ("this year", "bu yıl"),
    "query.period.last_year": ("last year", "geçen yıl"),
    "query.period.all_time": ("all time", "tüm zamanlar"),
    "query.value.per_km": ("%@/km", "%@/km"),
    "query.answer.vehicle_prefix": ("%1$@: %2$@", "%1$@: %2$@"),
    "query.answer.empty": ("No records for this yet.", "Bunun için henüz kayıt yok."),
    "query.answer.distance": ("Distance (%1$@): %2$@ over %3$@ trips.", "Mesafe (%1$@): %3$@ yolculukta %2$@."),
    "query.answer.trip_count": ("Trips (%1$@): %2$@, %3$@ in total.", "Yolculuk (%1$@): %2$@, toplam %3$@."),
    "query.answer.expense_total": ("Spend (%1$@): %2$@.", "Harcama (%1$@): %2$@."),
    "query.answer.expense_breakdown": ("Spend (%1$@): %2$@. %3$@.", "Harcama (%1$@): %2$@. %3$@."),
    "query.answer.expense_category": (
        "%3$@ (%1$@): %2$@, %4$@ of all spend.",
        "%3$@ (%1$@): %2$@, tüm harcamanın %4$@ kadarı.",
    ),
    "query.answer.category_share": (
        "%2$@ share (%1$@): %3$@ of all spend, %4$@.",
        "%2$@ payı (%1$@): tüm harcamanın %3$@ kadarı, %4$@.",
    ),
    "query.answer.fuel_spend": ("Fuel (%1$@): %2$@.", "Yakıt (%1$@): %2$@."),
    "query.answer.fuel_spend_volume": ("Fuel (%1$@): %2$@ for %3$@.", "Yakıt (%1$@): %3$@ için %2$@."),
    "query.answer.cost_per_km": ("Cost per km (%1$@): %2$@ over %3$@.", "Km başı maliyet (%1$@): %3$@ için %2$@."),
    "query.answer.compare": (
        "Spend (%1$@): %2$@, previous period %3$@ (%4$@).",
        "Harcama (%1$@): %2$@, önceki dönem %3$@ (%4$@).",
    ),
    "query.answer.compare_no_previous": (
        "Spend (%1$@): %2$@. No spend in the previous period.",
        "Harcama (%1$@): %2$@. Önceki dönemde harcama yok.",
    ),
    "query.answer.top_category": (
        "Biggest category (%1$@): %2$@, %3$@ (%4$@ of all spend).",
        "En büyük kalem (%1$@): %2$@, %3$@ (tüm harcamanın %4$@ kadarı).",
    ),
    "query.answer.forecast": ("Month-end forecast: %@.", "Ay sonu tahmini: %@."),
    "query.answer.forecast_previous": (
        "Month-end forecast: %1$@. Last month: %2$@.",
        "Ay sonu tahmini: %1$@. Geçen ay: %2$@.",
    ),
    "query.answer.by_vehicle": ("Spend by vehicle (%1$@): %2$@. %3$@.", "Araca göre harcama (%1$@): %2$@. %3$@."),
    "query.answer.average_monthly": (
        "Monthly average (%1$@): %2$@ over %3$@ months.",
        "Aylık ortalama (%1$@): %3$@ ayda ortalama %2$@.",
    ),
    "query.answer.installments": (
        "%1$@ upcoming installments, %2$@ in total. Next: %3$@.",
        "%1$@ yaklaşan taksit, toplam %2$@. Sıradaki: %3$@.",
    ),
    "query.answer.last_fill": ("Last fill-up: %1$@ on %2$@.", "Son yakıt alımı: %2$@, %1$@."),
    "query.answer.last_fill_volume": (
        "Last fill-up: %1$@ for %3$@ on %2$@.",
        "Son yakıt alımı: %2$@, %3$@ için %1$@.",
    ),
    "query.answer.next_service_days": ("%1$@ is due in %2$@ days (%3$@).", "%1$@: %2$@ gün kaldı (%3$@)."),
    "query.answer.next_service_overdue": ("%1$@ is %2$@ days overdue.", "%1$@: %2$@ gün gecikti."),
    "query.answer.next_service_km": ("%1$@ is due in %2$@.", "%1$@: %2$@ kaldı."),
    "query.answer.next_service.setup": (
        "Add a service or inspection reminder to see what is due next.",
        "Sıradakini görmek için bir bakım veya muayene hatırlatması ekle.",
    ),
    "query.answer.fuel_range": (
        "Estimated range: %1$@, about %2$@ left in the tank.",
        "Tahmini menzil: %1$@, depoda yaklaşık %2$@ kaldı.",
    ),
    "query.answer.fuel_range.setup": (
        "Enter the tank capacity and mark a fill-up as full to estimate the range.",
        "Menzili tahmin etmek için depo hacmini gir ve bir dolumu 'Depo full' olarak işaretle.",
    ),
    # Fuel, tank, and receipts
    "vehicles.care.expense.fuel_volume": ("Litres", "Litre"),
    "vehicles.care.expense.fuel_volume.unit": ("L", "L"),
    "vehicles.care.expense.full_tank": ("Filled to Full", "Depo Full"),
    "vehicles.care.expense.category.suggestion": ("Suggested category: %@", "Önerilen kategori: %@"),
    "vehicles.care.expense.receipt.scan.litres": ("Receipt shows %@ L", "Fişte %@ L okundu"),
    "vehicles.tank_capacity": ("Tank Capacity", "Depo Hacmi"),
    "vehicles.tank_capacity.placeholder": ("L", "L"),
    "vehicles.fuel_status.section": ("Fuel Estimate", "Yakıt Tahmini"),
    "vehicles.fuel_status.footer": (
        "An estimate from your fill-ups and trips. It stays on this device.",
        "Dolumlarından ve yolculuklarından hesaplanan bir tahmindir. Bu cihazda kalır.",
    ),
    "vehicles.fuel_status.litres": ("About %1$@ of %2$@ L", "Yaklaşık %1$@ / %2$@ L"),
    "vehicles.fuel_status.range": ("Estimated range: %@", "Tahmini menzil: %@"),
    "vehicles.fuel_status.basis.measured": (
        "Uses your measured consumption · last full fill %@",
        "Ölçülen tüketimine göre · son full dolum %@",
    ),
    "vehicles.fuel_status.basis.setting": (
        "Uses the vehicle's consumption setting · last full fill %@",
        "Araç ayarındaki tüketime göre · son full dolum %@",
    ),
    "vehicles.fuel_status.consumed": (
        "About %1$@ L used since the last full fill (%2$@).",
        "Son full dolumdan (%2$@) bu yana yaklaşık %1$@ L yakıldı.",
    ),
    "vehicles.fuel_status.setup.capacity": (
        "Enter the tank capacity in the vehicle settings to see the fuel level.",
        "Yakıt seviyesini görmek için araç ayarlarında depo hacmini gir.",
    ),
    "vehicles.fuel_status.setup.full_fill": (
        "Mark a fill-up as Filled to Full to start the estimate.",
        "Tahmini başlatmak için bir dolumu 'Depo Full' olarak işaretle.",
    ),
    "vehicles.fuel_status.deviation.on_target": (
        "Over your last %d fills, the estimate matched what you used.",
        "Son %d dolumda tahmin, gerçek tüketimle örtüştü.",
    ),
    "vehicles.fuel_status.deviation.more": (
        "Over your last %1$d fills, you used %2$d%% more than estimated.",
        "Son %1$d dolumda tahminden %%%2$d fazla yakıt kullandın.",
    ),
    "vehicles.fuel_status.deviation.less": (
        "Over your last %1$d fills, you used %2$d%% less than estimated.",
        "Son %1$d dolumda tahminden %%%2$d az yakıt kullandın.",
    ),
    "vehicles.fuel_status.low_reminder": ("Remind Me When Fuel Is Low", "Yakıt Azalınca Hatırlat"),
    "vehicles.fuel_status.notification.title": ("Fuel may be low", "Yakıt azalmış olabilir"),
    "vehicles.fuel_status.notification.body": (
        "%@ is estimated to have less than 15%% fuel left.",
        "%@ deposunda tahminen %%15'ten az yakıt kaldı.",
    ),
    "vehicles.fuel_status.notification.body.range": (
        "%1$@: estimated range %2$@.",
        "%1$@: tahmini menzil %2$@.",
    ),
    # Reading a photo (odometer, pump display)
    "display_reading.odometer.title": ("Read Odometer", "Kilometre Sayacını Oku"),
    "display_reading.pump.title": ("Read Pump Display", "Pompa Ekranını Oku"),
    "display_reading.odometer.source.subtitle": (
        "Take or choose a photo of the odometer. The photo is read on this iPhone and not saved.",
        "Sayacın fotoğrafını çek ya da seç. Fotoğraf bu iPhone'da okunur ve kaydedilmez.",
    ),
    "display_reading.pump.source.subtitle": (
        "Take or choose a photo of the pump display. The photo is read on this iPhone and not saved.",
        "Pompa ekranının fotoğrafını çek ya da seç. Fotoğraf bu iPhone'da okunur ve kaydedilmez.",
    ),
    "display_reading.choose.subtitle": ("Pick a photo you already took", "Önceden çektiğin bir fotoğrafı seç"),
    "display_reading.odometer.camera.subtitle": (
        "Only while parked. Fill the frame with the odometer.",
        "Yalnızca araç park hâlindeyken. Sayacı kadraja doldur.",
    ),
    "display_reading.pump.camera.subtitle": (
        "Fill the frame with the litres and the amount.",
        "Litre ve tutarı kadraja doldur.",
    ),
    "display_reading.warning.message": (
        "Compare the value with the photo. If it is wrong, type it yourself.",
        "Değeri fotoğrafla karşılaştır. Yanlışsa kendin yaz.",
    ),
    "display_reading.not_found": ("No readable value found in this photo.", "Bu fotoğrafta okunabilir bir değer bulunamadı."),
    "vehicles.care.expense.receipt.hint.fuel": (
        "One photo fills the amount and the litres. It stays on this iPhone.",
        "Tek fotoğrafla tutar ve litre dolar. Fotoğraf bu iPhone’da kalır.",
    ),
    "vehicles.care.expense.receipt.options": (
        "Receipt options",
        "Fiş seçenekleri",
    ),
    "vehicles.care.expense.receipt.attached.hint": (
        "Tap to view",
        "Görmek için dokun",
    ),
    "vehicles.care.expense.receipt.scan.litres.kept": (
        "The litres you typed stay as they are.",
        "Yazdığın litre değişmeyecek.",
    ),
    "vehicles.care.expense.receipt.scan.litres.missing": (
        "No litres were found on this receipt",
        "Bu fişte litre bulunamadı",
    ),
    "vehicles.care.expense.receipt.scan.litres.missing.message": (
        "Type the litres in the form, or read the pump display.",
        "Litreyi formda kendin yaz ya da pompa ekranını okut.",
    ),
    "vehicles.care.expense.receipt.scan.use_both": (
        "Use Amount and Litres",
        "Tutarı ve Litreyi Kullan",
    ),
    "vehicles.care.expense.receipt.scan.use_litres": (
        "Use the Litres",
        "Litreyi Kullan",
    ),
    "display_reading.use": ("Use This Value", "Bu Değeri Kullan"),
}


def entry(key: str, en: str, tr: str) -> str:
    def unit(value: str) -> str:
        return (
            '          "stringUnit" : {\n'
            '            "state" : "translated",\n'
            f'            "value" : {json.dumps(value, ensure_ascii=False)}\n'
            "          }"
        )

    return (
        f"    {json.dumps(key, ensure_ascii=False)} : {{\n"
        '      "extractionState" : "manual",\n'
        '      "localizations" : {\n'
        '        "en" : {\n'
        f"{unit(en)}\n"
        "        },\n"
        '        "tr" : {\n'
        f"{unit(tr)}\n"
        "        }\n"
        "      }\n"
        "    }"
    )


def main() -> None:
    text = CATALOG.read_text(encoding="utf-8")
    existing = set(json.loads(text)["strings"].keys())
    new = [entry(k, en, tr) for k, (en, tr) in STRINGS.items() if k not in existing]
    if not new:
        print("nothing to add")
        return
    anchor = '    }\n  },\n  "version" : "1.1"'
    if anchor not in text:
        raise SystemExit("catalog tail not found")
    text = text.replace(anchor, "    },\n" + ",\n".join(new) + '\n  },\n  "version" : "1.1"', 1)
    json.loads(text)
    CATALOG.write_text(text, encoding="utf-8")
    print(f"added {len(new)} strings")


if __name__ == "__main__":
    main()
