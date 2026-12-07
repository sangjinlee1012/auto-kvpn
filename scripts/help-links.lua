-- Keep links between the bundled Markdown guides usable without internet access.
function Link(link)
    for _, guide in ipairs({"usage", "status-details", "installation"}) do
        if link.target == guide .. ".md" or link.target:match("^" .. guide:gsub("%-", "%%-") .. "%.md#") then
            link.target = link.target:gsub("%.md", ".html", 1)
            return link
        end
    end
end
