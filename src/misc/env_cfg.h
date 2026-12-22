#pragma once

#include "daScript/misc/env_cfg.h"

namespace das {
    const char * get_dasenv_gc_break_on_id ();
    const char * get_dasenv_jobque_threads ();
    const char * get_dasenv_jobque_affinity ();
    const char * get_dasenv_jobque_limit_order ();
    const char * get_dasenv_jobque_team_rank_gate ();
    const char * get_dasenv_jobque_team_eager_exit ();
    const char * get_dasenv_team_prof ();
}
