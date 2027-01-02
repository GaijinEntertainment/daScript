#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "../../src/builtin/module_builtin_fio_temp.h"

#include <fstream>

using namespace das;

#if !DAS_NO_FILEIO

namespace das {
    char * builtin_fs_create_temp_file ( const char * prefix,
        const char * ext, char * & error, Context * ctx, LineInfoArg * at );
    char * builtin_fs_create_temp_directory ( const char * prefix,
        char * & error, Context * ctx, LineInfoArg * at );
}

struct TempCreationRoot {
    Context ctx;
    std::filesystem::path path;

    TempCreationRoot () {
        ctx.setup(0, 0, CodeOfPolicies(), AnnotationArgumentList());
        char * error = nullptr;
        auto name = builtin_fs_create_temp_directory(
            "das_temp_test", error, &ctx, nullptr);
        REQUIRE(error == nullptr);
        REQUIRE(name != nullptr);
        path = std::filesystem::u8path(name);
    }

    ~TempCreationRoot () {
        std::error_code ec;
        std::filesystem::remove_all(path, ec);
    }
};

TEST_CASE("temporary entries retry collisions without changing files") {
    TempCreationRoot root;
    auto prefix = (root.path /
        std::filesystem::u8path(u8"entry_\u6e2c\u8a66")).u8string();
    for ( bool directory : { false, true } ) {
        std::mt19937 gen(395);
        auto original = gen;
        std::error_code ec;
        auto occupied = create_temp_path(
            prefix.c_str(), ".tmp", false, gen, ec);
        REQUIRE_FALSE(ec);
        REQUIRE_FALSE(occupied.empty());
        {
            std::ofstream out(occupied);
            out << "keep this file";
            REQUIRE(out.good());
        }
        gen = original;
        auto created = create_temp_path(
            prefix.c_str(), ".tmp", directory, gen, ec);
        REQUIRE_FALSE(ec);
        CHECK_FALSE(created.empty());
        CHECK(created != occupied);
        CHECK(std::filesystem::is_directory(created) == directory);
        std::ifstream in(occupied);
        std::string contents((std::istreambuf_iterator<char>(in)), {});
        CHECK(contents == "keep this file");
    }
}

TEST_CASE("temporary entries report exhausted collisions") {
    TempCreationRoot root;
    for ( bool directory : { false, true } ) {
        auto prefix = (root.path / (directory ? "dir" : "file")).u8string();
        std::mt19937 gen(395);
        auto original = gen;
        std::error_code ec;
        for ( int i = 0; i < 100; ++i ) {
            auto path = create_temp_path(
                prefix.c_str(), "", directory, gen, ec);
            REQUIRE_FALSE(ec);
            REQUIRE_FALSE(path.empty());
            REQUIRE(std::filesystem::exists(path));
        }
        gen = original;
        auto path = create_temp_path(
            prefix.c_str(), "", directory, gen, ec);
        CHECK(path.empty());
        CHECK(ec == std::errc::file_exists);
    }
}

TEST_CASE("temporary file builtin returns a newly created empty file") {
    TempCreationRoot root;
    auto prefix = (root.path / "entry").u8string();
    char * error = nullptr;
    auto name = builtin_fs_create_temp_file(
        prefix.c_str(), ".tmp", error, &root.ctx, nullptr);
    REQUIRE(error == nullptr);
    REQUIRE(name != nullptr);
    auto path = std::filesystem::u8path(name);
    CHECK(std::filesystem::is_regular_file(path));
    CHECK(std::filesystem::file_size(path) == 0);
    CHECK(path.extension() == ".tmp");
}

TEST_CASE("temporary entries report creation errors through the builtins") {
    TempCreationRoot root;
    auto prefix = (root.path / "missing" / "entry").u8string();
    char * error = nullptr;
    CHECK(builtin_fs_create_temp_file(
        prefix.c_str(), ".tmp", error, &root.ctx, nullptr) == nullptr);
    REQUIRE(error != nullptr);
    CHECK(error[0] != '\0');
    error = nullptr;
    CHECK(builtin_fs_create_temp_directory(
        prefix.c_str(), error, &root.ctx, nullptr) == nullptr);
    REQUIRE(error != nullptr);
    CHECK(error[0] != '\0');
}

TEST_CASE("temporary entries stop on a creation error other than collision") {
    TempCreationRoot root;
    auto prefix = (root.path / "missing" / "entry").u8string();
    for ( bool directory : { false, true } ) {
        std::mt19937 gen(395);
        auto after_one_attempt = gen;
        std::uniform_int_distribution<uint32_t> dis;
        dis(after_one_attempt);
        std::error_code ec;
        CHECK(create_temp_path(
            prefix.c_str(), "", directory, gen, ec).empty());
        CHECK(ec == std::errc::no_such_file_or_directory);
        CHECK(gen == after_one_attempt);
    }
}

#else

TEST_CASE("temporary entries are unavailable without file IO") {
    std::mt19937 gen(395);
    std::error_code ec;
    CHECK(create_temp_path("tmp", "", false, gen, ec).empty());
    CHECK(ec == std::errc::operation_not_supported);
}

#endif
