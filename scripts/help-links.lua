-- A Pandoc filter for build-help.sh: a link from one bundled guide to another points at its HTML copy, so the
-- guides link to each other without internet access. build-help.sh names the guides in HELP_GUIDES.
local guides = {}
for guide in (os.getenv("HELP_GUIDES") or ""):gmatch("%S+") do table.insert(guides, guide) end

function Link(link)
    for _, guide in ipairs(guides) do
        if link.target == guide .. ".md" or link.target:match("^" .. guide:gsub("%-", "%%-") .. "%.md#") then
            link.target = link.target:gsub("%.md", ".html", 1)
            return link
        end
    end
end
