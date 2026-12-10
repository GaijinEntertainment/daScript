#include "daScript/misc/platform.h"

#include "daScript/ast/ast_hot_reload.h"

namespace das {

    struct FileStamp {
        int64_t mtime = -1;
        int64_t size = -1;
    };

    static FileStamp stamp ( const FileAccessPtr & access, const string & fileName ) {
        FileStamp st;
        st.mtime = access->getFileMtime(fileName);
        st.size = access->getFileSize(fileName);
        return st;
    }

    struct HotReload::Impl {
        struct WatchedFile {
            int64_t                 mtime = -1;
            int64_t                 size = -1;
            das_safe_set<string>    scripts;
        };
        mutable mutex                           lock;
        das_safe_map<string, WatchedFile>       watched;
        das_safe_map<string, vector<string>>    scriptFiles;
    };

    static das_safe_set<string> dependencyFiles ( const string & fileName, const ModuleGroup & group ) {
        das_safe_set<string> deps;
        deps.insert(fileName);
        das_hash_set<Module *> visited;
        vector<Module *> work;
        group.foreach([&](Module * mod) {
            if ( visited.insert(mod).second ) work.push_back(mod);
            return true;
        }, "*");
        while ( !work.empty() ) {
            auto mod = work.back();
            work.pop_back();
            if ( !mod->fileName.empty() ) deps.insert(mod->fileName);
            for ( auto & dep : mod->requireModule ) {
                if ( dep.first && visited.insert(dep.first).second ) work.push_back(dep.first);
            }
        }
        return deps;
    }

    HotReload::HotReload() : impl(make_unique<Impl>()) {
    }

    HotReload::~HotReload() {
    }

    void HotReload::add ( const string & fileName, const ModuleGroup & libGroup, const FileAccessPtr & access ) {
        vector<pair<string,FileStamp>> stamped;
        for ( auto & dep : dependencyFiles(fileName, libGroup) ) {
            stamped.emplace_back(dep, stamp(access, dep));
        }
        lock_guard<mutex> guard(impl->lock);
        auto & list = impl->scriptFiles[fileName];
        for ( auto & dep : list ) {
            auto it = impl->watched.find(dep);
            if ( it == impl->watched.end() ) continue;
            it->second.scripts.erase(fileName);
            if ( it->second.scripts.empty() ) impl->watched.erase(it);
        }
        list.clear();
        for ( auto & sf : stamped ) {
            auto & wf = impl->watched[sf.first];
            wf.mtime = sf.second.mtime;
            wf.size = sf.second.size;
            wf.scripts.insert(fileName);
            list.push_back(sf.first);
        }
    }

    vector<string> HotReload::reload ( const FileAccessPtr & access ) {
        vector<string> changed;
        for ( auto & name : files() ) {
            auto st = stamp(access, name);
            lock_guard<mutex> guard(impl->lock);
            auto it = impl->watched.find(name);
            if ( it != impl->watched.end() && (it->second.mtime != st.mtime || it->second.size != st.size) ) {
                changed.push_back(name);
            }
        }
        return reload(access, changed);
    }

    vector<string> HotReload::reload ( const FileAccessPtr & access, const vector<string> & changedFiles ) {
        vector<FileStamp> stamps;
        stamps.reserve(changedFiles.size());
        for ( auto & name : changedFiles ) {
            stamps.push_back(stamp(access, name));
        }
        das_set<string> changed;
        das_safe_set<string> scripts;
        {
            lock_guard<mutex> guard(impl->lock);
            for ( size_t i = 0; i != changedFiles.size(); ++i ) {
                changed.insert(changedFiles[i]);
                auto it = impl->watched.find(changedFiles[i]);
                if ( it == impl->watched.end() ) continue;
                it->second.mtime = stamps[i].mtime;
                it->second.size = stamps[i].size;
                scripts.insert(it->second.scripts.begin(), it->second.scripts.end());
            }
        }
        if ( !changed.empty() ) Module::ClearSharedModules(changed);
        return vector<string>(scripts.begin(), scripts.end());
    }

    vector<string> HotReload::files () const {
        lock_guard<mutex> guard(impl->lock);
        vector<string> res;
        res.reserve(impl->watched.size());
        for ( auto & wf : impl->watched ) res.push_back(wf.first);
        return res;
    }
}
