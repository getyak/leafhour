#!/usr/bin/python3
"""Prepare a CI-only TAP, then forward packets as an unprivileged account.

The root bootstrap opens the namespace and TAP descriptors. The long-lived
slirp process runs outside that network namespace, inside the restricted rootfs,
without root UID, capabilities, supplementary groups, or inherited credentials.
"""
import fcntl
import os
import pwd
import struct
import subprocess

assert os.getuid() == 0
account = pwd.getpwnam('leafhour-ci-net')
host = os.open('/proc/self/ns/net', os.O_RDONLY | os.O_CLOEXEC)
target = os.open('/run/netns/leafhour-ci', os.O_RDONLY | os.O_CLOEXEC)
os.setns(target, os.CLONE_NEWNET)
tap = os.open('/dev/net/tun', os.O_RDWR | os.O_CLOEXEC)
fcntl.ioctl(tap, 0x400454CA, struct.pack('16sH22x', b'tap0', 0x0002 | 0x1000))
for arguments in [
    ['addr', 'replace', '10.0.2.100/24', 'dev', 'tap0'],
    ['link', 'set', 'tap0', 'mtu', '1500', 'up'],
    ['route', 'replace', 'default', 'via', '10.0.2.2', 'dev', 'tap0'],
]:
    subprocess.run(['/usr/sbin/ip', *arguments], check=True)
os.setns(host, os.CLONE_NEWNET)
os.close(host)
os.close(target)
if tap != 3:
    os.dup2(tap, 3, inheritable=True)
    os.close(tap)
else:
    os.set_inheritable(3, True)
os.setgroups([])
os.setgid(account.pw_gid)
os.setuid(account.pw_uid)
assert os.getuid() != 0
os.execve('/usr/bin/slirp4netns', [
    '/usr/bin/slirp4netns', '--disable-host-loopback', '--disable-dns',
    '--netns-type=tapfd', '--enable-seccomp', '3',
], {'PATH': '/usr/sbin:/usr/bin:/sbin:/bin', 'HOME': '/nonexistent', 'LANG': 'C.UTF-8'})
