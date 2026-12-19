-- Начало суток для всех: от этой отметки сервер и клиенты считают время дня (shared/DayCycle).
workspace:SetAttribute("DayCycleEpoch", workspace:GetServerTimeNow())
