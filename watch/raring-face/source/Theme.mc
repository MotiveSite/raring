module Theme {
    function fg(light) { return light ? 0x000000 : 0xFFFFFF; }
    function bg(light) { return light ? 0xFFFFFF : 0x000000; }
    function track(light) { return light ? 0x555555 : 0xAAAAAA; }
    // The hues are Edge's, shared with the watch app; this is the face's
    // whole palette, paper and ink included.
    function blue(light) { return Edge.blue(light); }
    function stress(light) { return Edge.stress(light); }
    // Exertion's number: green reached or a bit extra, amber well past, ink
    // below the aim and while it is learning.
    function aimState(m) { return m[:prov] ? 0 : Edge.aimState(m[:exe], m[:lo], m[:hi]); }
    function aim(m, light) { return Edge.aimColour(aimState(m), light, fg(light)); }
    function rec(v, light) { return v == null ? fg(light) : Edge.recColour(v, light); }
}
