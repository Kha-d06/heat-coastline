--!strict
--[[
	The world reacting to players (WorldReactionService):
	  News     — headlines for big moments, pushed to everyone (Net.NewsFlash) and kept in a
	             short backlog for the phone News app.
	  District heat — crimes raise a district's heat (decays with a half-life). Hot districts
	             are watched harder (detection ×), pay police on patrol there, and stop paying
	             crews protection money during a crackdown.
	  Protection — crews that own a district's turf collect dirty cash from local shops.
	Published as ReplicatedStorage attributes `DistrictHeat_<District>` (0..100).
]]

return table.freeze({
	CrimeHeat = table.freeze({
		HeistAlarm = 14,
		Robbery = 7,
		AssaultOnOfficer = 6,
		Assault = 3,
		Carjacking = 3,
		VehicleTheft = 2,
		Smuggling = 3,
		EvadingPolice = 1,
		StreetRacing = 1,
	}),
	HalfLifeSeconds = 600,
	MaxHeat = 100,
	HotThreshold = 40, -- headline + detection bonus
	CrackdownThreshold = 70, -- no protection money
	HotDetectionMultiplier = 1.15,
	PatrolPay = table.freeze({
		MinHeat = 15,
		PayPerMinuteAtMax = 400, -- scaled by heat / MaxHeat
	}),
	Protection = table.freeze({
		IntervalSeconds = 600,
		PayPerDistrict = 1500, -- dirty cash, split across online crew members
	}),
	News = table.freeze({
		Backlog = 12,
		ArrestMinStars = 4,
	}),
})
