#!/bin/sh
# dracut-emergency sources its hooks: ps5-rollback runs as a child, so nothing in it can end or alter the emergency shell
/usr/bin/ps5-rollback || :
