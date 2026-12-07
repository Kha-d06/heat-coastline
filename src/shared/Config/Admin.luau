--!strict
--[[
	Admin & moderation (Phase 30). Add moderator user ids to UserIds, or set a group and
	minimum rank. The experience creator is always an admin; in Studio everyone is, so the
	panel can be tested. Cash grants are Studio-only unless AllowCashGrants is flipped.
]]

return table.freeze({
	UserIds = table.freeze({} :: { number }),
	GroupId = 0,
	MinGroupRank = 254,
	CreatorIsAdmin = true,
	StudioIsAdmin = true,
	AllowCashGrants = false,
	BanStore = "Bans_v1",
	AuditSize = 60,
	ReportCooldownSeconds = 60,
	MaxReports = 20,
	BanDurations = table.freeze({ 3600, 86400, 7 * 86400, 0 } :: { number }), -- 0 = permanent
	Reasons = table.freeze({ "Exploiting", "Harassment", "Spam", "Inappropriate content", "Griefing" } :: { string }),
	OpenKey = Enum.KeyCode.F8,
})
