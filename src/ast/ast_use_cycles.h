#pragma once

#include "daScript/ast/ast.h"

namespace das {

    class UseCycles {
    public:
        explicit UseCycles ( bool globals ) : throughGlobals(globals) {}
        bool onCycle ( const Variable * var, const Function * func ) {
            const void * node = keyOf(var, func);
            if ( order.find(node) == order.end() ) walk(var, func);
            return cyclic.find(node) != cyclic.end();
        }
    private:
        static constexpr uint32_t CLOSED = UINT32_MAX;
        static const void * keyOf ( const Variable * var, const Function * func ) {
            return var ? (const void *) var : (const void *) func;
        }
        uint32_t walk ( const Variable * var, const Function * func ) {
            const void * node = keyOf(var, func);
            const uint32_t own = uint32_t(order.size());
            const size_t first = open.size();
            order[node] = own;
            open.push_back(node);
            uint32_t lowest = own;
            bool cycle = false;
            auto follow = [&]( const Variable * useVar, const Function * useFunc ) {
                const void * use = keyOf(useVar, useFunc);
                cycle |= use == node;
                auto met = order.find(use);
                lowest = das::min(lowest, met == order.end() ? walk(useVar, useFunc) : met->second);
            };
            if ( throughGlobals ) {
                for ( auto use : var ? var->useGlobalVariables : func->useGlobalVariables ) follow(use, nullptr);
            }
            for ( auto use : var ? var->useFunctions : func->useFunctions ) follow(nullptr, use);
            if ( lowest == own ) {
                cycle |= open.size() - first > 1;
                for ( size_t i = first; i != open.size(); ++i ) {
                    order[open[i]] = CLOSED;
                    if ( cycle ) cyclic.insert(open[i]);
                }
                open.resize(first);
            }
            return lowest;
        }
        bool throughGlobals;
        das_hash_map<const void *, uint32_t> order;
        das_hash_set<const void *> cyclic;
        vector<const void *> open;
    };
}
