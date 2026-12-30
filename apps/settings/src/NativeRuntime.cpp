#include "NativeBundlePrivate.h"

#include <QCoreApplication>
#include <QDeadlineTimer>
#include <QFile>
#include <QProcess>
#include <QTemporaryDir>
#include <cstring>
#include <elf.h>
#include <unistd.h>

namespace NativeBundle {
namespace {
void elfCheck(bool ok)
{
    require(ok, "NATIVE_ELF", "Unsupported native executable or loader.");
}
template<typename T>
T readAt(QByteArrayView data, quint64 offset)
{
    elfCheck(offset <= quint64(data.size()) && sizeof(T) <= quint64(data.size()) - offset);
    T value{};
    std::memcpy(&value, data.data() + offset, sizeof(T));
    return value;
}
QByteArray loader(const QString &cpu)
{
    return cpu == "aarch64" ? "/lib/ld-linux-aarch64.so.1" : "/lib64/ld-linux-x86-64.so.2";
}
void runCheck(const QString &program, const QStringList &args, QTemporaryDir &tmp,
              const AppCatalog::Cancelled &cancelled, bool qt)
{
    QProcess child;
    child.setWorkingDirectory(tmp.path());
    QProcessEnvironment env;
    env.insert("HOME", tmp.path());
    env.insert("XDG_RUNTIME_DIR", tmp.path());
    env.insert("LC_ALL", "C");
    if (qt) {
        const auto session = qgetenv("XDG_SESSION_TYPE");
        if (session == "wayland" || !qEnvironmentVariableIsEmpty("WAYLAND_DISPLAY"))
            env.insert("KOS_NATIVE_SESSION", "wayland");
        else if (session == "x11" || !qEnvironmentVariableIsEmpty("DISPLAY"))
            env.insert("KOS_NATIVE_SESSION", "x11");
    }
    env.insert("QT_QPA_PLATFORM", "offscreen");
    env.insert("QT_QUICK_BACKEND", "software");
    env.insert("QT_QPA_OFFSCREEN_NO_GLX", "1");
#ifdef KOS_NATIVE_TEST_FIXTURES
    // Private CI sysroots are available only in the separate fixture executable.
    for (const auto name : {"LD_LIBRARY_PATH", "QT_PLUGIN_PATH", "QML_IMPORT_PATH", "QT_QPA_PLATFORM_PLUGIN_PATH"})
        if (qEnvironmentVariableIsSet(name)) env.insert(name, qEnvironmentVariable(name));
#endif
    child.setProcessEnvironment(env);
    child.setProcessChannelMode(QProcess::MergedChannels);
    child.start(program, args);
    const QDeadlineTimer limit(12000);
    while (child.state() != QProcess::NotRunning && !child.waitForFinished(75)) {
        if (limit.hasExpired() || cancelled()) {
            child.kill();
            child.waitForFinished(1500);
            checkpoint(cancelled);
            throw Failure{"NATIVE_RUNTIME", "Runtime check timed out."};
        }
    }
    const auto output = child.readAll();
    const bool ok = child.error() != QProcess::FailedToStart && child.exitStatus() == QProcess::NormalExit
        && !child.exitCode() && !output.contains("not found");
    if (qt)
        require(ok && output.contains("nextkde-native-qt-ok"), "NATIVE_QML",
                "Required Qt Quick modules, desktop or image plugins are unavailable.");
    else
        require(ok && output.contains("libQt6Core.so.6 => /"), "NATIVE_RUNTIME",
                "A required shared library or symbol version is unavailable.");
}
}

void validateElf(const QByteArray &binary, const QString &arch)
{
    const QByteArrayView bytes(binary);
    const auto hdr = readAt<Elf64_Ehdr>(bytes, 0);
    elfCheck(!std::memcmp(hdr.e_ident, ELFMAG, SELFMAG) && hdr.e_ident[EI_CLASS] == ELFCLASS64
        && hdr.e_ident[EI_DATA] == ELFDATA2LSB && hdr.e_ident[EI_VERSION] == EV_CURRENT
        && hdr.e_type == ET_DYN && hdr.e_machine == (arch == "aarch64" ? EM_AARCH64 : EM_X86_64)
        && hdr.e_ehsize == sizeof(hdr) && hdr.e_phentsize == sizeof(Elf64_Phdr)
        && hdr.e_phnum > 0 && hdr.e_phnum <= 128 && hdr.e_phoff < quint64(bytes.size()));
    const auto page = ::sysconf(_SC_PAGESIZE);
    elfCheck(page > 0 && hdr.e_version == EV_CURRENT && hdr.e_entry != 0);
    const auto pageSize = quint64(page);
    int interpreters = 0, stacks = 0;
    quint64 nextPage = 0;
    bool entryMapped = false;
    QList<Elf64_Phdr> segments;
    Elf64_Phdr dynamic{};
    for (int i = 0; i < hdr.e_phnum; ++i) {
        const auto ph = readAt<Elf64_Phdr>(bytes, hdr.e_phoff + i * sizeof(Elf64_Phdr));
        elfCheck(ph.p_offset <= quint64(bytes.size()) && ph.p_filesz <= quint64(bytes.size()) - ph.p_offset);
        if (ph.p_type == PT_INTERP) {
            ++interpreters;
            elfCheck(bytes.sliced(ph.p_offset, ph.p_filesz) == loader(arch) + '\0');
        } else if (ph.p_type == PT_DYNAMIC) {
            elfCheck(!dynamic.p_filesz && ph.p_filesz && ph.p_filesz <= 65536);
            dynamic = ph;
        } else if (ph.p_type == PT_LOAD) {
            // A single file-backed mapping must describe each inspected
            // address. Include page rounding so later mappings cannot alias it.
            elfCheck(!(ph.p_flags & PF_X && ph.p_flags & PF_W) && ph.p_flags & PF_R
                && ph.p_filesz <= ph.p_memsz && ph.p_vaddr < 512ULL * 1024 * 1024
                && ph.p_memsz <= 512ULL * 1024 * 1024 - ph.p_vaddr
                && ph.p_offset % pageSize == ph.p_vaddr % pageSize
                && ph.p_vaddr / pageSize >= nextPage);
            if (segments.isEmpty()) {
                elfCheck(!ph.p_offset && !ph.p_vaddr
                    && ph.p_filesz >= hdr.e_phoff + hdr.e_phnum * sizeof(Elf64_Phdr));
            }
            nextPage = (ph.p_vaddr + ph.p_memsz + pageSize - 1) / pageSize;
            if (ph.p_flags & PF_X && hdr.e_entry >= ph.p_vaddr
                && hdr.e_entry - ph.p_vaddr < ph.p_filesz) entryMapped = true;
            segments.append(ph);
        } else if (ph.p_type == PT_GNU_STACK) {
            ++stacks;
            elfCheck(!(ph.p_flags & PF_X));
        }
    }
    elfCheck(interpreters == 1 && stacks == 1 && entryMapped && dynamic.p_filesz
        && dynamic.p_filesz == dynamic.p_memsz && dynamic.p_filesz % sizeof(Elf64_Dyn) == 0);
    bool mapped = false;
    for (const auto &seg : segments) {
        if (dynamic.p_vaddr < seg.p_vaddr || dynamic.p_vaddr - seg.p_vaddr >= seg.p_filesz) continue;
        const auto delta = dynamic.p_vaddr - seg.p_vaddr;
        elfCheck(!mapped && dynamic.p_filesz <= seg.p_filesz - delta && dynamic.p_offset == seg.p_offset + delta);
        mapped = true;
    }
    elfCheck(mapped);
    quint64 strings = 0, size = 0;
    QList<quint64> needed;
    bool end = false, pie = false;
    for (quint64 i = 0; i < dynamic.p_filesz; i += sizeof(Elf64_Dyn)) {
        const auto sym = readAt<Elf64_Dyn>(bytes, dynamic.p_offset + i);
        if (sym.d_tag == DT_NULL) { end = true; break; }
        if (sym.d_tag == DT_STRTAB) { elfCheck(!strings); strings = sym.d_un.d_ptr; }
        if (sym.d_tag == DT_STRSZ) { elfCheck(!size); size = sym.d_un.d_val; }
        if (sym.d_tag == DT_NEEDED) needed.append(sym.d_un.d_val);
        if (sym.d_tag == DT_FLAGS_1) {
            elfCheck(!pie && (sym.d_un.d_val & DF_1_PIE));
            pie = true;
        }
        elfCheck(sym.d_tag != DT_TEXTREL && !(sym.d_tag == DT_FLAGS && (sym.d_un.d_val & DF_TEXTREL)));
        elfCheck(sym.d_tag != DT_RPATH && sym.d_tag != DT_RUNPATH && sym.d_tag != DT_AUDIT
            && sym.d_tag != DT_DEPAUDIT && sym.d_tag != DT_FILTER && sym.d_tag != DT_AUXILIARY);
    }
    elfCheck(end && pie && strings && size && !needed.isEmpty() && needed.size() <= 48);
    QByteArrayView table;
    for (const auto &seg : segments) {
        if (strings < seg.p_vaddr || strings - seg.p_vaddr >= seg.p_filesz) continue;
        const quint64 delta = strings - seg.p_vaddr;
        elfCheck(table.isEmpty() && size <= seg.p_filesz - delta);
        table = bytes.sliced(seg.p_offset + delta, size);
    }
    bool qt = false;
    for (const auto index : needed) {
        elfCheck(index < quint64(table.size()));
        const auto text = table.sliced(index);
        const auto n = text.indexOf('\0');
        elfCheck(n > 0 && n < 80);
        const auto name = QString::fromLatin1(text.first(n));
        elfCheck(matches(R"(lib(Qt6(Core|Gui|Quick|QuickControls2|Qml|QmlModels|Network|DBus|Svg|Widgets)\.so\.6|stdc\+\+\.so\.6|m\.so\.6|gcc_s\.so\.1|c\.so\.6))", name));
        qt |= name == "libQt6Core.so.6";
    }
    elfCheck(qt);
}

void checkRuntime(const QString &executable, const AppCatalog::Cancelled &cancelled)
{
    checkpoint(cancelled);
    checkHostAbi();
    require(::access(QFile::encodeName(executable), X_OK) == 0, "NATIVE_NOEXEC",
            "The user application directory does not permit running programs.");
    QTemporaryDir tmp;
    require(tmp.isValid(), "NATIVE_SPACE", "Cannot create a temporary runtime-check directory.");
    // A fixed system loader only lists dependencies. Neither the package entry
    // point nor a package-supplied interpreter is executed during installation.
    runCheck(QString::fromLatin1(loader(architecture())), {"--list", executable}, tmp, cancelled, false);
    const auto cli = QCoreApplication::applicationDirPath() + "/kos-apps";
    runCheck(cli, {"--probe-native-qt-runtime"}, tmp, cancelled, true);
}
}
