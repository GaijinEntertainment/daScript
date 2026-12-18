namespace das {
    using GlswCB = GcRootLambda;

    struct GlswCallbacks {
        GlswCB  keyCB;
        GlswCB  charCB;
        GlswCB  cursorCB;
        GlswCB  cursorEnterCB;
        GlswCB  mouseCB;
        GlswCB  scrollCB;
    };
}
