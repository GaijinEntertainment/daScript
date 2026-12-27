#pragma once

#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/dyn_modules.h"
#include "daScript/misc/das_root.h"

inline das::unique_ptr<das::Context> simulateScript ( const das::string & name, const das::string & text,
        const das::CodeOfPolicies & policies ) {
    using namespace das;
    auto fileName = getDasRoot() + "/tests-cpp/small/" + name;
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    REQUIRE_MESSAGE(require_dynamic_modules(fAccess, getDasRoot(), getDasRoot(), {}, logs), logs.str());
    fAccess->setFileInfo(fileName, make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
    ModuleGroup libGroup;
    auto program = compileDaScript(fileName, fAccess, logs, libGroup, policies);
    for ( auto & err : program->errors ) logs << reportError(err.at, err.what, err.extra, err.fixme, err.cerr);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto context = make_unique<Context>(program->getContextStackSize());
    REQUIRE_MESSAGE(program->simulate(*context, logs), logs.str());
    return context;
}
