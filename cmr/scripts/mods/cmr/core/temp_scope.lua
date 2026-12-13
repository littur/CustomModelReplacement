-- Only values that own their storage may be returned by a scoped function.
return function(probe)
    return function(label, fn, ...)
        if not (Script and Script.temp_count and Script.set_temp_count) then return fn(...) end
        local v,q,m=Script.temp_count()
        local ok,a,b,c,d,e,f,g=pcall(fn,...)
        local av,aq,am=Script.temp_count()
        Script.set_temp_count(v,q,m)
        if probe then probe(label,av-v,aq-q,am-m,av,aq,am) end
        if not ok then error(a,0) end
        return a,b,c,d,e,f,g
    end
end
