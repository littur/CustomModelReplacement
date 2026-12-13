local order = {"body_driver", "animation", "physics", "weapon"}

return function(skeleton, stages)
    assert(skeleton and stages.body_driver, "IAS needs a bound skeleton and Body Driver")
    return function(frame)
        -- Begin from the authored pose so a dropped clip or physics chain cannot
        -- leave its previous output on a bone.
        if not frame.preserve_rest then skeleton:restore() end
        for _, name in ipairs(order) do
            local stage = stages[name]
            if stage then stage(skeleton, frame) end
        end
    end
end
