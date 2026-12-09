--!strict
-- Every CollectionService tag used in Studio. Never hard-code tag strings elsewhere.

local Tags = table.freeze({
	-- Debug
	StreamProbe = "StreamProbe",

	-- World & highway network
	RegionVolume = "RegionVolume",
	RoadNode = "RoadNode",
	SpeedTrap = "SpeedTrap",
	TollGate = "TollGate",
	FuelPump = "FuelPump",
	RepairBay = "RepairBay",
	ModShop = "ModShop",
	Dealership = "Dealership",
	ParkedVehicleSpawn = "ParkedVehicleSpawn",
	-- Traffic signals (Phase 32): lamp heads (NodeId, Axis) and junction boxes (NodeId, HalfX, HalfZ)
	TrafficSignal = "TrafficSignal",
	SignalJunction = "SignalJunction",
	Vehicle = "Vehicle",

	-- Jobs & logistics
	JobDepot = "JobDepot",

	-- Cruising & racing
	MeetupZone = "MeetupZone",
	-- Driving activities (Phase 27)
	DriftZone = "DriftZone",
	DragStart = "DragStart",
	DragFinish = "DragFinish",
	TrailCheckpoint = "TrailCheckpoint",
	DerbyArena = "DerbyArena",

	-- Housing & showroom (Phase 28)
	ApartmentEntrance = "ApartmentEntrance",
	ShowroomPedestal = "ShowroomPedestal",
	ShowroomCar = "ShowroomCar",

	-- Crews (Phase 29)
	CrewHQ = "CrewHQ",
	RaceStart = "RaceStart",
	RaceCheckpoint = "RaceCheckpoint",

	-- Robberies & heists
	RobberyTarget = "RobberyTarget",
	SecurityCamera = "SecurityCamera",
	LaserGrid = "LaserGrid",
	HackPanel = "HackPanel",
	DisplayCase = "DisplayCase",
	Fence = "Fence",
	LootPile = "LootPile",
	VaultDoor = "VaultDoor",
	TeamPrompt = "TeamPrompt",
	ConvoyRoute = "ConvoyRoute",

	-- Combat & law (Phase 3-4)
	BlackMarket = "BlackMarket",
	Armory = "Armory",
	JailCell = "JailCell",
	CuffPrompt = "CuffPrompt",
	Deployable = "Deployable",
	SafeZone = "SafeZone",
	Witness = "Witness",
	Wardrobe = "Wardrobe",
	Safehouse = "Safehouse",
	SpawnPoint = "SpawnPoint",
	Marina = "Marina",
	Helipad = "Helipad",

	-- Getaways (Phase 19)
	HideSpot = "HideSpot",
	CarWash = "CarWash",

	-- Police career (Phase 24, runtime only)
	Evidence = "Evidence",
})

return Tags
